//! Encrypted connections on the local network.
//!
//! Each device has one key for life. TLS 1.3 runs with these keys directly instead of certificates, so every
//! connection is encrypted and both sides know exactly which device they talk to.

use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use anyhow::{bail, Context, Result};
use iroh::{PublicKey, SecretKey};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::AlwaysResolvesClientRawPublicKeys;
use rustls::crypto::{ring, verify_tls13_signature_with_raw_key, CryptoProvider};
use rustls::pki_types::{
    CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, ServerName, SubjectPublicKeyInfoDer,
    UnixTime,
};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::server::AlwaysResolvesServerRawPublicKeys;
use rustls::sign::CertifiedKey;
use rustls::{
    ClientConfig, DigitallySignedStruct, DistinguishedName, Error, ServerConfig, SignatureScheme,
};
use tokio::net::TcpStream;
use tokio_rustls::{TlsAcceptor, TlsConnector, TlsStream};

/// How a public Ed25519 key starts in its standard encoding (RFC 8410).
const PUBLIC_HEAD: [u8; 12] = [48, 42, 48, 5, 6, 3, 43, 101, 112, 3, 33, 0];
const PRIVATE_HEAD: [u8; 16] = [48, 46, 2, 1, 0, 48, 5, 6, 3, 43, 101, 112, 4, 34, 4, 32];
const PROTOCOL: &[u8] = b"husnexa-send/1";
const HANDSHAKE: Duration = Duration::from_secs(8);

/// Accepts any device whose signature is right. Which device it is gets checked after the handshake.
#[derive(Debug)]
struct AnyDevice(Arc<CryptoProvider>);

impl AnyDevice {
    fn check(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        verify_tls13_signature_with_raw_key(
            message,
            &SubjectPublicKeyInfoDer::from(cert.as_ref()),
            signature,
            &self.0.signature_verification_algorithms,
        )
    }
}

fn is_device_key(cert: &CertificateDer<'_>) -> Result<(), Error> {
    match public_key(cert) {
        Some(_) => Ok(()),
        None => Err(rustls::CertificateError::BadEncoding.into()),
    }
}

fn public_key(cert: &CertificateDer<'_>) -> Option<PublicKey> {
    let key = cert.as_ref().strip_prefix(&PUBLIC_HEAD)?;
    PublicKey::from_bytes(key.try_into().ok()?).ok()
}

fn no_tls12() -> Result<HandshakeSignatureValid, Error> {
    Err(rustls::PeerIncompatible::Tls12NotOffered.into())
}

impl ServerCertVerifier for AnyDevice {
    fn verify_server_cert(
        &self,
        cert: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        is_device_key(cert).map(|_| ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        no_tls12()
    }
    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        self.check(message, cert, signature)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }
    fn requires_raw_public_keys(&self) -> bool {
        true
    }
}

impl ClientCertVerifier for AnyDevice {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }
    fn verify_client_cert(
        &self,
        cert: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: UnixTime,
    ) -> Result<ClientCertVerified, Error> {
        is_device_key(cert).map(|_| ClientCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        no_tls12()
    }
    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        self.check(message, cert, signature)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }
    fn requires_raw_public_keys(&self) -> bool {
        true
    }
}

pub struct Secure {
    client: TlsConnector,
    server: TlsAcceptor,
}

impl Secure {
    pub fn new(key: &SecretKey) -> Result<Self> {
        let provider = Arc::new(ring::default_provider());
        let private = [&PRIVATE_HEAD[..], &key.to_bytes()].concat();
        let private = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(private));
        let public = [&PUBLIC_HEAD[..], key.public().as_bytes()].concat();
        let own = Arc::new(CertifiedKey::new(
            vec![CertificateDer::from(public)],
            provider.key_provider.load_private_key(private)?,
        ));
        let any = Arc::new(AnyDevice(provider.clone()));
        let versions = &[&rustls::version::TLS13];

        let mut client = ClientConfig::builder_with_provider(provider.clone())
            .with_protocol_versions(versions)?
            .dangerous()
            .with_custom_certificate_verifier(any.clone())
            .with_client_cert_resolver(Arc::new(AlwaysResolvesClientRawPublicKeys::new(
                own.clone(),
            )));
        client.alpn_protocols = vec![PROTOCOL.to_vec()];
        client.enable_sni = false;

        let mut server = ServerConfig::builder_with_provider(provider)
            .with_protocol_versions(versions)?
            .with_client_cert_verifier(any)
            .with_cert_resolver(Arc::new(AlwaysResolvesServerRawPublicKeys::new(own)));
        server.alpn_protocols = vec![PROTOCOL.to_vec()];

        Ok(Self {
            client: TlsConnector::from(Arc::new(client)),
            server: TlsAcceptor::from(Arc::new(server)),
        })
    }

    /// Connects to one certain device. Another device at this address is refused before anything is sent.
    pub async fn connect(&self, addr: SocketAddr, id: &str) -> Result<TlsStream<TcpStream>> {
        let stream = tokio::time::timeout(Duration::from_secs(4), TcpStream::connect(addr))
            .await
            .context("not_reachable")?
            .context("not_reachable")?;
        prepare(&stream)?;
        let name = ServerName::IpAddress(addr.ip().into());
        let stream = tokio::time::timeout(HANDSHAKE, self.client.connect(name, stream))
            .await
            .context("not_reachable")?
            .context("not_reachable")?;
        let stream = TlsStream::from(stream);
        if peer(&stream)? != id {
            bail!("wrong_device");
        }
        Ok(stream)
    }

    pub async fn accept(&self, stream: TcpStream) -> Result<(TlsStream<TcpStream>, String)> {
        prepare(&stream)?;
        let stream = tokio::time::timeout(HANDSHAKE, self.server.accept(stream)).await??;
        let stream = TlsStream::from(stream);
        let id = peer(&stream)?;
        Ok((stream, id))
    }
}

fn prepare(stream: &TcpStream) -> Result<()> {
    stream.set_nodelay(true)?;
    // Notices within about half a minute when the other device has left the network.
    let alive = socket2::TcpKeepalive::new()
        .with_time(Duration::from_secs(10))
        .with_interval(Duration::from_secs(5))
        .with_retries(4);
    socket2::SockRef::from(stream).set_tcp_keepalive(&alive)?;
    Ok(())
}

fn peer(stream: &TlsStream<TcpStream>) -> Result<String> {
    let (_, session) = stream.get_ref();
    session
        .peer_certificates()
        .and_then(|certs| public_key(certs.first()?))
        .map(|key| key.to_string())
        .context("no_identity")
}
