//! Moves the files of one offer over a connection, whatever kind of connection it is.

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{self, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::pin::pin;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::io::{AsyncRead, AsyncWrite, AsyncWriteExt};
use tokio::sync::{mpsc, OwnedMutexGuard};
use tokio::task::spawn_blocking;
use tokio::time::{sleep, timeout};

use crate::disk::{read_at, Claim, FileInfo, Item, Saver, MAX_FILES};
use crate::job::{Job, Phase};
use crate::wire::{self, Device, Frame, Have, Message, CHUNK};

/// How a try ended.
#[derive(Debug, PartialEq, Eq)]
pub enum End {
    Done,
    Declined,
    Cancelled,
    /// The connection broke. Trying again makes sense.
    Lost,
    Failed(String),
}

/// Nothing moves for this long: the other device is gone.
const STALLED: Duration = Duration::from_secs(30);

fn disk_error(e: &anyhow::Error) -> String {
    let full = e
        .chain()
        .filter_map(|e| e.downcast_ref::<io::Error>())
        .any(|e| matches!(e.kind(), io::ErrorKind::StorageFull | io::ErrorKind::QuotaExceeded));
    if full {
        "disk_full".into()
    } else {
        format!("{e:#}")
    }
}

/// The hash of the first bytes of a file, or `None` if it is shorter or nobody waits for it any more.
fn hash_start(file: &File, bytes: u64, stop: impl Fn() -> bool) -> io::Result<Option<String>> {
    let mut hash = blake3::Hasher::new();
    let mut buffer = vec![0; 1024 * 1024];
    let mut at = 0;
    while at < bytes {
        if stop() {
            return Ok(None);
        }
        let want = buffer.len().min((bytes - at) as usize);
        match read_at(file, &mut buffer[..want], at)? {
            0 => return Ok(None),
            n => {
                hash.update(&buffer[..n]);
                at += n as u64;
            }
        }
    }
    Ok(Some(hash.finalize().to_hex().to_string()))
}

enum Piece {
    File(usize, u64),
    Data(Vec<u8>),
    Problem(String),
}

/// Reads all files on a thread of its own, a little ahead of the network.
fn read_files(items: &[Item], starts: &[u64], tx: &mpsc::Sender<Piece>) -> anyhow::Result<()> {
    for (index, item) in items.iter().enumerate() {
        let mut at = starts[index];
        if tx.blocking_send(Piece::File(index, at)).is_err() {
            return Ok(());
        }
        if at == item.info.size {
            continue;
        }
        let file = item.open()?;
        while at < item.info.size {
            let mut buffer = vec![0; CHUNK.min((item.info.size - at) as usize)];
            let n = read_at(&file, &mut buffer, at)?;
            if n == 0 {
                anyhow::bail!("file_changed: {}", item.info.name);
            }
            buffer.truncate(n);
            at += n as u64;
            if tx.blocking_send(Piece::Data(buffer)).is_err() {
                return Ok(());
            }
        }
    }
    Ok(())
}

/// Offers the files, waits for the answer and sends what the other device does not have yet.
/// `accepted` is set as soon as the other user said yes.
pub async fn send<R, W>(
    r: &mut R,
    w: &mut W,
    me: &Device,
    items: Arc<Vec<Item>>,
    text: Option<String>,
    job: &Job,
    accepted: &mut bool,
) -> End
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let offer = Message::Offer {
        from: me.clone(),
        files: items.iter().map(|i| i.info.clone()).collect(),
        text,
        transfer: job.token.clone(),
    };
    if let Err(e) = wire::say(w, &offer).await {
        return match e.to_string().as_str() {
            "too_many_files" => End::Failed("too_many_files".into()),
            _ => End::Lost,
        };
    }
    let have = tokio::select! {
        answer = wire::read_message(r) => match answer {
            Ok(Message::Accept { have }) => have,
            Ok(Message::Decline) => return End::Declined,
            Ok(Message::Cancel) => return End::Cancelled,
            Ok(Message::Problem { reason }) => return End::Failed(reason),
            Ok(_) => return End::Failed("bad_message".into()),
            Err(_) => return End::Lost,
        },
        _ = job.cancelled() => {
            let _ = timeout(Duration::from_secs(2), wire::say(w, &Message::Cancel)).await;
            return End::Cancelled;
        }
    };
    *accepted = true;

    let (tx, mut rx) = mpsc::channel(6);
    let sent = job.sent.lock().unwrap().clone();
    let reader_items = items.clone();
    let (starts_tx, starts_rx) = tokio::sync::oneshot::channel();
    spawn_blocking(move || {
        let mut starts = vec![0; reader_items.len()];
        let mut seen = HashSet::new();
        for have in have {
            let Some(item) = reader_items.get(have.file) else { continue };
            // Once for each file: hashing is work, and the other device must not order more of it than needed.
            if have.bytes == 0 || have.bytes > item.info.size || !seen.insert(have.file) {
                continue;
            }
            if have.hash.is_empty() {
                if sent.get(&have.file).is_some_and(|s| have.bytes <= *s) && item.is_unchanged() {
                    starts[have.file] = have.bytes;
                }
                continue;
            }
            let hash = item.open().and_then(|f| hash_start(&f, have.bytes, || tx.is_closed()));
            if matches!(hash, Ok(Some(hash)) if hash == have.hash) {
                starts[have.file] = have.bytes;
            }
        }
        let _ = starts_tx.send(starts.iter().sum::<u64>());
        if let Err(e) = read_files(&reader_items, &starts, &tx) {
            let _ = tx.blocking_send(Piece::Problem(disk_error(&e)));
        }
    });

    // While sending, the other side only speaks when something is wrong, and at the very end.
    let mut back = pin!(wire::read_message(r));
    let mut stop = pin!(async {
        job.cancelled().await;
        // Usually the loop below notices first and says goodbye properly.
        sleep(Duration::from_secs(2)).await;
    });
    let ended = |message: anyhow::Result<Message>| match message {
        Ok(Message::Cancel) => End::Cancelled,
        Ok(Message::Problem { reason }) => End::Failed(reason),
        Ok(_) => End::Failed("bad_message".into()),
        Err(_) => End::Lost,
    };
    tokio::select! {
        done = starts_rx => job.begin(done.unwrap_or(0)),
        message = &mut back => return ended(message),
        _ = &mut stop => return End::Cancelled,
    }
    let mut name = String::new();
    let mut current = (0, 0);
    while let Some(piece) = rx.recv().await {
        if job.is_cancelled() {
            let _ = timeout(Duration::from_secs(2), wire::say(w, &Message::Cancel)).await;
            return End::Cancelled;
        }
        let mut bytes = 0;
        let write = async {
            match &piece {
                Piece::File(file, start) => {
                    let (file, start) = (*file, *start);
                    wire::say(w, &Message::File { file, start }).await
                }
                Piece::Data(data) => wire::send_data(w, data).await,
                Piece::Problem(reason) => {
                    let reason = reason.clone();
                    wire::say(w, &Message::Problem { reason }).await
                }
            }
        };
        tokio::select! {
            result = timeout(STALLED, write) => match result {
                Ok(Ok(())) => {}
                _ => {
                    // A message may explain why the connection was closed.
                    return match timeout(Duration::from_millis(500), &mut back).await {
                        Ok(message) => ended(message),
                        Err(_) => End::Lost,
                    };
                }
            },
            message = &mut back => return ended(message),
            _ = &mut stop => return End::Cancelled,
        }
        match piece {
            Piece::File(file, start) => {
                name = items[file].info.name.clone();
                current = (file, start);
            }
            Piece::Data(data) => bytes = data.len() as u64,
            Piece::Problem(reason) => return End::Failed(reason),
        }
        current.1 += bytes;
        {
            let mut sent = job.sent.lock().unwrap();
            let most = sent.entry(current.0).or_default();
            *most = current.1.max(*most);
        }
        job.moved(bytes, &name);
    }
    if wire::say(w, &Message::End).await.is_err() {
        return End::Lost;
    }
    tokio::select! {
        message = &mut back => match message {
            Ok(Message::Saved) => End::Done,
            other => ended(other),
        },
        _ = &mut stop => End::Cancelled,
    }
}

pub struct Offer {
    pub from: Device,
    pub files: Vec<FileInfo>,
    pub text: Option<String>,
    pub transfer: String,
}

/// Longer texts belong into a file.
pub const MAX_TEXT: usize = 1_000_000;
/// The app counts in numbers that are exact up to here.
const MAX_BYTES: u64 = 1 << 53;

impl Offer {
    /// Everything in it comes from another device. `None` when no honest app would say this.
    pub fn check(mut self) -> Option<Self> {
        self.from.shorten();
        let total = self.files.iter().try_fold(0u64, |sum, f| sum.checked_add(f.size))?;
        let honest = total <= MAX_BYTES
            && self.files.len() <= MAX_FILES
            && self.files.iter().all(|f| f.name.len() <= 4096 && f.modified <= MAX_BYTES)
            && self.text.as_ref().is_none_or(|t| t.len() <= MAX_TEXT)
            && self.transfer.len() <= 64
            && (!self.files.is_empty() || self.text.is_some());
        honest.then_some(self)
    }
}

/// A file that is completely here.
#[derive(Clone)]
pub struct Whole {
    path: PathBuf,
    /// It came with this transfer and was not here before.
    new: bool,
}

/// What a receiver keeps between two tries.
#[derive(Default)]
pub struct Kept {
    whole: HashMap<usize, Whole>,
    /// How many bytes of each file came with this transfer. They need no second look.
    known: HashMap<usize, u64>,
}

pub type Finished = Arc<Mutex<Kept>>;

struct Writer {
    saver: Saver,
    files: Vec<FileInfo>,
    parts: Vec<Claim>,
    finished: Finished,
    /// Each file is written once. Otherwise a sender could fill the disk with copies nobody agreed to.
    begun: HashSet<usize>,
    current: Option<(usize, File, u64)>,
}

impl Writer {
    fn new(saver: Saver, offer: (String, Vec<FileInfo>), finished: Finished) -> Self {
        let (owner, files) = offer;
        let parts = files.iter().map(|info| saver.claim(&owner, info)).collect();
        Self { saver, files, parts, finished, begun: HashSet::new(), current: None }
    }

    /// Which parts are already here.
    fn have(&self, stop: impl Fn() -> bool) -> anyhow::Result<Vec<Have>> {
        self.saver.prepare()?;
        let mut list = Vec::new();
        for (index, info) in self.files.iter().enumerate() {
            let (kept, known) = {
                let mut kept = self.finished.lock().unwrap();
                (kept.whole.remove(&index), kept.known.get(&index).copied())
            };
            let whole = kept
                .filter(|w| w.path.exists())
                .or_else(|| self.saver.existing(info).map(|path| Whole { path, new: false }));
            let path = whole.as_ref().map_or(self.parts[index].path(), |w| &w.path);
            let Ok(file) = File::open(path) else { continue };
            let bytes = file.metadata()?.len();
            if info.size == 0 {
                if let Some(whole) = whole {
                    self.finished.lock().unwrap().whole.insert(index, whole);
                }
                continue;
            }
            if bytes == 0 || bytes > info.size {
                continue;
            }
            let hash = match known {
                Some(known) if known == bytes => Some(String::new()),
                _ => hash_start(&file, bytes, &stop)?,
            };
            if let Some(hash) = hash {
                if let Some(whole) = whole {
                    self.finished.lock().unwrap().whole.insert(index, whole);
                }
                list.push(Have { file: index, bytes, hash });
            }
        }
        Ok(list)
    }

    /// Better to say it now than after an hour.
    fn check_room(&self, have: &[Have]) -> io::Result<()> {
        let have: HashMap<_, _> = have.iter().map(|h| (h.file, h.bytes)).collect();
        let left: Vec<_> = self.files.iter().enumerate()
            .map(|(i, info)| (info, info.size - have.get(&i).unwrap_or(&0)))
            .collect();
        if self.saver.has_room(&left) { Ok(()) } else { Err(io::ErrorKind::StorageFull.into()) }
    }

    fn begin(&mut self, index: usize, start: u64) -> anyhow::Result<()> {
        anyhow::ensure!(self.current.is_none(), "bad_message");
        let info = self.files.get(index).ok_or_else(|| anyhow::anyhow!("bad_message"))?;
        anyhow::ensure!(start <= info.size && self.begun.insert(index), "bad_message");
        let whole = self.finished.lock().unwrap().whole.get(&index).cloned();
        if whole.is_some() && start == info.size {
            return Ok(());
        }
        anyhow::ensure!(!whole.is_some_and(|w| w.new), "file_changed: {}", info.name);
        self.finished.lock().unwrap().whole.remove(&index);
        let part = self.parts[index].path();
        let mut file = File::options().create(true).write(true).truncate(false).open(part)?;
        anyhow::ensure!(file.metadata()?.len() >= start, "bad_message");
        file.set_len(start)?;
        file.seek(SeekFrom::Start(start))?;
        self.finished.lock().unwrap().known.insert(index, start);
        self.current = Some((index, file, info.size - start));
        self.finish_if_complete()
    }

    fn write(&mut self, data: &[u8]) -> anyhow::Result<()> {
        let Some((index, file, left)) = &mut self.current else {
            anyhow::bail!("bad_message")
        };
        anyhow::ensure!(data.len() as u64 <= *left, "bad_message");
        file.write_all(data)?;
        *left -= data.len() as u64;
        *self.finished.lock().unwrap().known.entry(*index).or_default() += data.len() as u64;
        self.finish_if_complete()
    }

    fn finish_if_complete(&mut self) -> anyhow::Result<()> {
        if !matches!(self.current, Some((_, _, 0))) {
            return Ok(());
        }
        let (index, file, _) = self.current.take().unwrap();
        drop(file);
        let path = self.saver.finish(self.parts[index].path(), &self.files[index])?;
        self.finished.lock().unwrap().whole.insert(index, Whole { path, new: true });
        Ok(())
    }

    fn end(&mut self) -> anyhow::Result<()> {
        let finished = self.finished.lock().unwrap().whole.len();
        anyhow::ensure!(finished == self.files.len(), "bad_message");
        self.parts.clear();
        self.saver.tidy();
        Ok(())
    }
}

/// Accepts the offer and saves the files. The guard is held until the last byte is on the disk, so that a new
/// try never writes at the same time as the one it replaces.
#[allow(clippy::too_many_arguments)]
pub async fn receive<R, W>(
    r: &mut R,
    w: &mut W,
    offer: &Offer,
    saver: Saver,
    finished: Finished,
    guard: OwnedMutexGuard<()>,
    job: &Job,
) -> End
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let end = receive_files(r, w, offer, saver, finished, guard, job).await;
    let last = match &end {
        End::Done => Message::Saved,
        End::Cancelled => Message::Cancel,
        End::Failed(reason) => Message::Problem { reason: reason.clone() },
        _ => return end,
    };
    let _ = timeout(Duration::from_secs(5), wire::say(w, &last)).await;
    // Closing while data is still arriving would throw our last message away.
    let _ = timeout(Duration::from_secs(2), async {
        let _ = w.shutdown().await;
        tokio::io::copy(r, &mut tokio::io::sink()).await
    })
    .await;
    end
}

async fn receive_files<R, W>(
    r: &mut R,
    w: &mut W,
    offer: &Offer,
    saver: Saver,
    finished: Finished,
    guard: OwnedMutexGuard<()>,
    job: &Job,
) -> End
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let files = (offer.from.id.clone(), offer.files.clone());
    let (tx, mut rx) = mpsc::channel::<Piece>(6);
    let (have_tx, have_rx) = tokio::sync::oneshot::channel();
    let thread = spawn_blocking(move || -> anyhow::Result<()> {
        // Dropped in the opposite order: the names of the parts are free before the next try starts.
        let _guard = guard;
        let mut writer = Writer::new(saver, files, finished);
        let have = writer.have(|| have_tx.is_closed())?;
        writer.check_room(&have)?;
        let _ = have_tx.send(have);
        while let Some(piece) = rx.blocking_recv() {
            match piece {
                Piece::File(index, start) => writer.begin(index, start)?,
                Piece::Data(data) => writer.write(&data)?,
                // The connection broke: keep what is there.
                Piece::Problem(_) => return Ok(()),
            }
        }
        writer.end()
    });
    let problem = |result: Result<anyhow::Result<()>, tokio::task::JoinError>| match result {
        Ok(Ok(())) => End::Lost,
        Ok(Err(e)) => End::Failed(disk_error(&e)),
        Err(_) => End::Failed("internal".into()),
    };
    let have = tokio::select! {
        have = have_rx => have,
        _ = job.cancelled() => return End::Cancelled,
    };
    let Ok(have) = have else {
        return problem(thread.await);
    };
    let start = have.iter().map(|h| h.bytes).sum();
    if wire::say(w, &Message::Accept { have }).await.is_err() {
        return End::Lost;
    }
    job.begin(start);

    let mut name = String::new();
    let end = loop {
        let frame = tokio::select! {
            frame = wire::read(r) => frame,
            _ = job.cancelled() => break End::Cancelled,
            // Writing has failed, for example because the disk is full.
            _ = tx.closed() => return problem(thread.await),
        };
        let piece = match frame {
            Ok(Frame::Data(data)) => {
                job.moved(data.len() as u64, &name);
                Piece::Data(data)
            }
            Ok(Frame::Message(Message::File { file, start })) => {
                if let Some(info) = offer.files.get(file) {
                    name.clone_from(&info.name);
                }
                Piece::File(file, start)
            }
            Ok(Frame::Message(Message::End)) => {
                drop(tx);
                return match thread.await {
                    Ok(Ok(())) => End::Done,
                    other => problem(other),
                };
            }
            Ok(Frame::Message(Message::Cancel)) => break End::Cancelled,
            Ok(Frame::Message(Message::Problem { reason })) => break End::Failed(reason),
            Ok(_) => break End::Failed("bad_message".into()),
            Err(_) => break End::Lost,
        };
        if tx.send(piece).await.is_err() {
            return problem(thread.await);
        }
    };
    let _ = tx.send(Piece::Problem(String::new())).await;
    drop(tx);
    let _ = thread.await;
    end
}

/// Tells the app how it ended.
pub fn finish(job: &Job, end: End) {
    job.set(|s| match end {
        End::Done => {
            s.phase = Phase::Done;
            s.done = s.total;
        }
        End::Declined => s.phase = Phase::Declined,
        End::Cancelled => s.phase = Phase::Cancelled,
        End::Lost => {
            s.phase = Phase::Failed;
            s.error = Some("lost".into());
        }
        End::Failed(reason) => {
            s.phase = Phase::Failed;
            s.error = Some(reason);
        }
    });
}

/// The saved files in the order of the offer.
pub fn saved(finished: &Finished) -> Vec<PathBuf> {
    let kept = finished.lock().unwrap();
    let mut list: Vec<_> = kept.whole.iter().map(|(i, w)| (*i, w.path.clone())).collect();
    list.sort_by_key(|(i, _)| *i);
    list.into_iter().map(|(_, p)| p).collect()
}

