//! What two devices say to each other, on Wi-Fi and far away alike.
//!
//! Every message is a frame: one byte for the kind, four bytes for the length, then the content. Messages are JSON,
//! file contents are raw.

use anyhow::{bail, Result};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

use crate::disk::FileInfo;

pub const CHUNK: usize = 256 * 1024;
const MAX_MESSAGE: usize = 8 * 1024 * 1024;

const MESSAGE: u8 = 1;
const DATA: u8 = 2;

/// One line of what a device says about itself.
pub fn short(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control() && !matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}'))
        .take(60)
        .collect()
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct Device {
    /// The public key. The connection proves that it is really this device.
    #[serde(default)]
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub model: String,
    /// `phone` or `pc`.
    #[serde(default)]
    pub kind: String,
    /// The picture that belongs to the name.
    #[serde(default)]
    pub mark: String,
}

impl Device {
    /// Another device may say anything about itself.
    pub fn shorten(&mut self) {
        for text in [&mut self.name, &mut self.model, &mut self.kind, &mut self.mark] {
            *text = short(text);
        }
    }
}

/// The receiver already has the beginning of a file. The hash shows whether it is the same beginning. It is empty
/// when the beginning came with this very transfer.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Have {
    pub file: usize,
    pub bytes: u64,
    pub hash: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "say", rename_all = "snake_case")]
pub enum Message {
    /// Far away, the receiver starts and shows that it knows the code.
    Fetch { from: Device, proof: String },
    Offer {
        from: Device,
        files: Vec<FileInfo>,
        #[serde(default)]
        text: Option<String>,
        /// A random word that stays the same when a broken transfer goes on.
        #[serde(default)]
        transfer: String,
    },
    Accept { have: Vec<Have> },
    Decline,
    /// The content follows, from this byte on.
    File { file: usize, start: u64 },
    /// Everything was sent.
    End,
    /// Everything was saved.
    Saved,
    /// The user stopped it.
    Cancel,
    /// The other side cannot go on, for example because its disk is full.
    Problem { reason: String },
}

pub enum Frame {
    Message(Message),
    Data(Vec<u8>),
}

pub async fn read<R: AsyncRead + Unpin>(r: &mut R) -> Result<Frame> {
    let mut head = [0; 5];
    r.read_exact(&mut head).await?;
    let len = u32::from_be_bytes(head[1..].try_into().unwrap()) as usize;
    let max = match head[0] {
        MESSAGE => MAX_MESSAGE,
        DATA => CHUNK,
        _ => bail!("bad_message"),
    };
    if len > max {
        bail!("bad_message");
    }
    // Memory grows with what really arrives, not with what was announced.
    let mut content = Vec::with_capacity(len.min(CHUNK));
    if (&mut *r).take(len as u64).read_to_end(&mut content).await? < len {
        return Err(std::io::Error::from(std::io::ErrorKind::UnexpectedEof).into());
    }
    if head[0] == DATA {
        return Ok(Frame::Data(content));
    }
    match serde_json::from_slice(&content) {
        Ok(message) => Ok(Frame::Message(message)),
        Err(_) => bail!("bad_message"),
    }
}

pub async fn read_message<R: AsyncRead + Unpin>(r: &mut R) -> Result<Message> {
    match read(r).await? {
        Frame::Message(message) => Ok(message),
        Frame::Data(_) => bail!("bad_message"),
    }
}

async fn write<W: AsyncWrite + Unpin>(w: &mut W, kind: u8, content: &[u8]) -> Result<()> {
    let mut head = [kind; 5];
    head[1..].copy_from_slice(&(content.len() as u32).to_be_bytes());
    w.write_all(&head).await?;
    w.write_all(content).await?;
    Ok(())
}

pub async fn say<W: AsyncWrite + Unpin>(w: &mut W, message: &Message) -> Result<()> {
    let content = serde_json::to_vec(message)?;
    if content.len() > MAX_MESSAGE {
        bail!("too_many_files");
    }
    write(w, MESSAGE, &content).await?;
    w.flush().await?;
    Ok(())
}

pub async fn send_data<W: AsyncWrite + Unpin>(w: &mut W, content: &[u8]) -> Result<()> {
    write(w, DATA, content).await
}
