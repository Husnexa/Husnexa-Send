//! Sending to another city or country with a short code.
//!
//! iroh opens a direct, encrypted connection between the two devices whenever their networks allow it. When they do
//! not, a public relay passes the encrypted data on without being able to read it.

use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use iroh::endpoint::{presets, Connection, ConnectionError, QuicTransportConfig, RecvStream, RelayMode, SendStream};
use iroh::{Endpoint, EndpointAddr, SecretKey};
use noq_proto::congestion::Bbr3Config;
use tokio::time::{sleep, timeout};

use crate::code::{self, Code};
use crate::disk::{Item, Source};
use crate::job::{Job, Phase};
use crate::transfer::{self, End, Offer};
use crate::wire::{self, Device, Message};
use crate::{decide, prepare, show_offer, Engine, Receiving, PATIENCE};

/// Tells a second receiver that the sender is still busy with the first one.
const BUSY: u32 = 1;
const PROTOCOL: &[u8] = b"husnexa-send/far/1";
/// How long to look for the sender before the code counts as wrong.
const FIND: Duration = Duration::from_secs(30);

/// In tests the address of the sender is passed on here instead of through the internet.
pub type Offline = Arc<Mutex<Option<EndpointAddr>>>;

async fn open(key: SecretKey, offline: bool) -> Result<Endpoint> {
    let builder = if offline {
        Endpoint::builder(presets::Minimal).relay_mode(RelayMode::Disabled)
    } else {
        Endpoint::builder(presets::N0)
    };
    // On a long way much data is under way at once.
    let transport = QuicTransportConfig::builder()
        .stream_receive_window((24u32 * 1024 * 1024).into())
        .receive_window((32u32 * 1024 * 1024).into())
        .send_window(32 * 1024 * 1024)
        .keep_alive_interval(Duration::from_secs(5))
        // Measures what the line can carry. The usual way slows down after every lost packet: with one lost in a
        // thousand it reached 70 % of a line of 20 Mbit/s and 40 ms, this one 90 %.
        .congestion_controller_factory(Arc::new(Bbr3Config::default()))
        .build();
    builder
        .secret_key(key)
        .alpns(vec![PROTOCOL.to_vec()])
        .transport_config(transport)
        .bind()
        .await
        .context("no_internet")
}

fn session(connection: &Connection) -> Result<[u8; 32]> {
    let mut bytes = [0; 32];
    connection
        .export_keying_material(&mut bytes, b"husnexa far proof", b"")
        .map_err(|_| anyhow::anyhow!("bad_message"))?;
    Ok(bytes)
}

/// Keeps the "direct or relay" display right while the connection lives.
async fn watch_path(connection: &Connection, job: &Job) {
    let mut last = None;
    loop {
        let direct = connection.paths().iter().find(|p| p.is_selected()).map(|p| p.is_ip());
        if direct.is_some() && direct != last {
            last = direct;
            job.set(|s| s.direct = direct);
        }
        sleep(Duration::from_millis(500)).await;
    }
}

async fn one_after_the_other(endpoint: &Endpoint) {
    while let Some(incoming) = endpoint.accept().await {
        tokio::spawn(async move {
            if let Ok(Ok(connection)) = timeout(Duration::from_secs(10), incoming).await {
                connection.close(BUSY.into(), b"");
            }
        });
    }
    std::future::pending().await
}

impl Engine {
    /// Offers files under a new code until the user stops it.
    pub fn send_far(self: &Arc<Self>, sources: Vec<Source>, text: Option<String>) -> u64 {
        let job = self.new_job(true, true);
        let engine = self.clone();
        let id = job.id();
        tokio::spawn(async move {
            let end = tokio::select! {
                end = engine.serve_far(&job, sources, text) => end,
                // Leaves time to tell the other device.
                _ = async { job.cancelled().await; sleep(Duration::from_secs(3)).await } => End::Cancelled,
            };
            transfer::finish(&job, end);
        });
        id
    }

    async fn serve_far(
        &self,
        job: &Arc<Job>,
        sources: Vec<Source>,
        text: Option<String>,
    ) -> End {
        let items = match prepare(job, sources, &text).await {
            Ok(items) => items,
            Err(end) => return end,
        };
        let code = Code::random();
        let endpoint = match open(code.key(), self.offline.is_some()).await {
            Ok(endpoint) => endpoint,
            Err(e) => return End::Failed(e.to_string()),
        };
        if let Some(offline) = &self.offline {
            *offline.lock().unwrap() = Some(endpoint.addr());
        } else if timeout(Duration::from_secs(20), endpoint.online()).await.is_err() {
            endpoint.close().await;
            return End::Failed("no_internet".into());
        }
        job.set(|s| {
            s.code = Some(code.to_string());
            s.phase = Phase::Code;
        });
        let end = loop {
            let incoming = tokio::select! {
                incoming = endpoint.accept() => incoming,
                _ = job.cancelled() => break End::Cancelled,
            };
            let Some(incoming) = incoming else {
                break End::Lost;
            };
            let Ok(Ok(connection)) = timeout(Duration::from_secs(10), incoming).await else {
                continue;
            };
            let end = tokio::select! {
                end = self.deliver(&connection, &code, items.clone(), &text, job) => end,
                _ = watch_path(&connection, job) => unreachable!(),
                _ = one_after_the_other(&endpoint) => unreachable!(),
            };
            match end {
                Some(End::Cancelled) if job.is_cancelled() => {
                    let _ = timeout(Duration::from_secs(1), connection.closed()).await;
                    break End::Cancelled;
                }
                Some(End::Failed(reason)) if reason.starts_with("file_changed") => {
                    break End::Failed(reason);
                }
                Some(End::Done) => job.set(|s| {
                    s.deliveries += 1;
                    s.done = s.total;
                    s.phase = Phase::Code;
                }),
                Some(End::Lost) => job.set(|s| s.phase = Phase::Again),
                // The code stays good: the other user may try once more.
                Some(_) => job.set(|s| s.phase = Phase::Code),
                None => {}
            }
            connection.close(0u32.into(), b"");
        };
        endpoint.close().await;
        end
    }

    /// `None` when the other side does not know the code.
    async fn deliver(
        &self,
        connection: &Connection,
        code: &Code,
        items: Arc<Vec<Item>>,
        text: &Option<String>,
        job: &Job,
    ) -> Option<End> {
        let hello = async {
            let (w, mut r) = connection.accept_bi().await.ok()?;
            let Message::Fetch { from, proof } = wire::read_message(&mut r).await.ok()? else {
                return None;
            };
            let expected = code::proof(code, &session(connection).ok()?);
            // Comparing hashes takes the same time wherever they differ.
            let same = blake3::hash(proof.as_bytes()) == blake3::hash(expected.as_bytes());
            same.then_some((from, w, r))
        };
        let (mut from, mut w, mut r) = timeout(Duration::from_secs(10), hello).await.ok()??;
        from.shorten();
        job.set(|s| s.peer = Some(Device { id: String::new(), ..from }));
        let me = self.me();
        let end = transfer::send(&mut r, &mut w, &me, items, text.clone(), job, &mut false).await;
        Some(end)
    }

    /// Finds what a code stands for and asks the user about it, like every other transfer.
    pub fn receive_far(self: &Arc<Self>, code: Code) -> u64 {
        let job = self.new_job(false, true);
        let engine = self.clone();
        let id = job.id();
        tokio::spawn(async move {
            let agreed = OnceLock::new();
            let end = tokio::select! {
                end = engine.fetch(&job, code, &agreed) => end,
                _ = async { job.cancelled().await; sleep(Duration::from_secs(3)).await } => End::Cancelled,
            };
            if let Some(receiving) = agreed.get() {
                receiving.clean(&end).await;
            }
            transfer::finish(&job, end);
        });
        id
    }

    async fn fetch(&self, job: &Arc<Job>, code: Code, agreed: &OnceLock<Arc<Receiving>>) -> End {
        let endpoint = match open(SecretKey::generate(), self.offline.is_some()).await {
            Ok(endpoint) => endpoint,
            Err(e) => return End::Failed(e.to_string()),
        };
        let mut met = false;
        let mut last_contact = Instant::now();
        let end = loop {
            let mut address = EndpointAddr::new(code.key().public());
            if let Some(offline) = &self.offline {
                address = offline.lock().unwrap().clone().unwrap_or(address);
            }
            let connection = tokio::select! {
                c = timeout(Duration::from_secs(12), endpoint.connect(address, PROTOCOL)) => c,
                _ = job.cancelled() => break End::Cancelled,
            };
            if let Ok(Ok(connection)) = connection {
                let end = tokio::select! {
                    end = self.fetch_once(&connection, &code, job, agreed) => end,
                    _ = watch_path(&connection, job) => unreachable!(),
                };
                let busy = matches!(connection.close_reason(),
                    Some(ConnectionError::ApplicationClosed(c)) if c.error_code == BUSY.into());
                connection.close(0u32.into(), b"");
                if end != End::Lost {
                    break end;
                }
                if busy {
                    // It is our turn when the other receiver is ready.
                    last_contact = Instant::now();
                    tokio::select! {
                        _ = sleep(Duration::from_secs(1)) => continue,
                        _ = job.cancelled() => break End::Cancelled,
                    }
                }
                met = true;
                last_contact = Instant::now();
                job.set(|s| s.phase = Phase::Again);
            } else if !met && last_contact.elapsed() > FIND {
                break End::Failed("code_not_found".into());
            } else if met && last_contact.elapsed() > PATIENCE {
                break End::Lost;
            }
            tokio::select! {
                _ = sleep(Duration::from_millis(700)) => {}
                _ = job.cancelled() => break End::Cancelled,
            }
        };
        endpoint.close().await;
        end
    }

    async fn fetch_once(
        &self,
        connection: &Connection,
        code: &Code,
        job: &Arc<Job>,
        agreed: &OnceLock<Arc<Receiving>>,
    ) -> End {
        let hello = async {
            let (mut w, mut r): (SendStream, RecvStream) = connection.open_bi().await?;
            let proof = code::proof(code, &session(connection)?);
            let from = self.me();
            wire::say(&mut w, &Message::Fetch { from, proof }).await?;
            match wire::read_message(&mut r).await? {
                Message::Offer { from, files, text, transfer } => {
                    let offer = Offer { from, files, text, transfer }.check();
                    anyhow::Ok((offer.context("bad_message")?, w, r))
                }
                _ => anyhow::bail!("bad_message"),
            }
        };
        let hello = tokio::select! {
            hello = timeout(Duration::from_secs(20), hello) => hello,
            _ = job.cancelled() => return End::Cancelled,
        };
        let Ok(Ok((offer, mut w, mut r))) = hello else {
            return End::Lost;
        };
        let receiving = match agreed.get() {
            // The yes was for these files and no others.
            Some(receiving) if !receiving.is_for(&offer) => return End::Failed("bad_message".into()),
            Some(receiving) => receiving,
            None => {
                show_offer(job, &offer);
                // Far away nobody has checked who this is; the star of a friend must not appear.
                job.set(|s| s.peer.as_mut().unwrap().id.clear());
                let gone = async { drop(connection.closed().await) };
                match decide(job, gone).await {
                    Ok(folders) => agreed.get_or_init(|| Receiving::new(job.clone(), folders)),
                    Err(End::Declined) => {
                        let _ = wire::say(&mut w, &Message::Decline).await;
                        let _ = timeout(Duration::from_secs(2), connection.closed()).await;
                        return End::Declined;
                    }
                    Err(_) => return End::Lost,
                }
            }
        };
        self.receive_once(receiving, &mut r, &mut w, &offer).await.unwrap_or(End::Lost)
    }
}
