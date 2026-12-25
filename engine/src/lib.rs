//! The engine of Husnexa Send.
//!
//! - `nearby` finds devices on the same network
//! - `secure` opens encrypted connections to them
//! - `far` connects two devices anywhere in the world with a short code
//! - `transfer` moves the files, the same way for both
//! - `web` lets devices without the app take part through a browser
//! - `ffi` is what the app calls

mod code;
mod disk;
pub mod far;
mod ffi;
mod job;
mod nearby;
mod release;
mod secure;
mod transfer;
mod web;
mod wire;

use std::collections::HashMap;
use std::future::Future;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, RwLock};
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use iroh::SecretKey;
use tokio::net::{TcpListener, TcpStream, UdpSocket};
use tokio::sync::{Notify, Semaphore};
use tokio::time::{sleep, timeout};

pub use code::Code;
pub use disk::{clear_parts, Folders, Item, Source};
pub use job::{Job, Phase, State};
pub use nearby::own_addresses;
pub use release::{is_signed, sign};
pub(crate) use disk::KEEP_PARTS;
use transfer::{End, Finished, Offer};
pub use wire::Device;
use wire::Message;

pub const PORT: u16 = 48717;

pub type Events = Arc<dyn Fn(String) + Send + Sync>;

/// After the connection broke, both sides wait this long for another try.
const PATIENCE: Duration = Duration::from_secs(90);

/// A transfer this device has said yes to.
pub(crate) struct Receiving {
    pub job: Arc<Job>,
    folders: Folders,
    finished: Finished,
    gate: Arc<tokio::sync::Mutex<()>>,
    takeover: Notify,
    tries: AtomicU32,
    /// Whose files these are, and which.
    offered: OnceLock<(String, Vec<disk::FileInfo>)>,
}

/// Questions from one address.
#[derive(Default)]
struct Asked {
    open: usize,
    times: Vec<Instant>,
}

/// Nobody should be able to bury the user under questions.
const OPEN_QUESTIONS: usize = 12;
const OPEN_FROM_ONE: usize = 3;
const OFTEN: (usize, Duration) = (20, Duration::from_secs(120));

/// One open question. It is counted until this is dropped.
pub(crate) struct Asking {
    engine: Arc<Engine>,
    from: IpAddr,
}

impl Drop for Asking {
    fn drop(&mut self) {
        if let Some(asked) = self.engine.asked.lock().unwrap().get_mut(&self.from) {
            asked.open -= 1;
        }
    }
}

impl Receiving {
    pub fn new(job: Arc<Job>, folders: Folders) -> Arc<Self> {
        Arc::new(Self {
            job,
            folders,
            finished: Default::default(),
            gate: Default::default(),
            takeover: Notify::new(),
            tries: AtomicU32::new(0),
            offered: OnceLock::new(),
        })
    }

    fn is_for(&self, offer: &Offer) -> bool {
        self.offered.get().is_none_or(|(_, files)| *files == offer.files)
    }

    /// Removes the unfinished files when the user has given up, or when they fill the disk. After a broken
    /// connection they stay for the next try.
    async fn clean(&self, end: &End) {
        if !matches!(end, End::Cancelled) && *end != End::Failed("disk_full".into()) {
            return;
        }
        let Some((owner, files)) = self.offered.get().cloned() else { return };
        let _guard = self.gate.lock().await;
        let saver = disk::Saver::new(self.folders.clone());
        let _ = tokio::task::spawn_blocking(move || {
            files.iter().for_each(|info| saver.discard(&owner, info));
            saver.tidy();
        })
        .await;
    }
}

pub struct Engine {
    me: RwLock<Device>,
    secure: secure::Secure,
    pub port: u16,
    /// Where the others usually listen, even if this device had to take another port.
    common_port: u16,
    events: Events,
    nearby: nearby::Nearby,
    look: Notify,
    everywhere: AtomicBool,
    pub visible: AtomicBool,
    jobs: Mutex<HashMap<u64, Arc<Job>>>,
    next_job: AtomicU64,
    receiving: Mutex<HashMap<String, Arc<Receiving>>>,
    asked: Mutex<HashMap<IpAddr, Asked>>,
    /// Connections that have not said yet what they want.
    strangers: Semaphore,
    web: Mutex<Option<web::Web>>,
    socket: Arc<UdpSocket>,
    tasks: Mutex<Vec<tokio::task::JoinHandle<()>>>,
    /// Only for tests: far connections without any server.
    pub offline: Option<far::Offline>,
}

/// Reads the key of this device, or makes one at the first start.
pub fn load_key(folder: &Path) -> Result<SecretKey> {
    load_key_file(&folder.join("device.key"))
}

pub fn load_key_file(path: &Path) -> Result<SecretKey> {
    if let Ok(bytes) = std::fs::read(path) {
        if let Ok(bytes) = <[u8; 32]>::try_from(bytes) {
            return Ok(SecretKey::from_bytes(&bytes));
        }
    }
    let key = SecretKey::generate();
    if let Some(folder) = path.parent() {
        std::fs::create_dir_all(folder)?;
    }
    std::fs::write(path, key.to_bytes()).context("cannot_save: device.key")?;
    Ok(key)
}

/// Only for tests: a connection over which anything can be said.
#[doc(hidden)]
pub async fn connect_as_stranger(port: u16, id: &str) -> Result<tokio_rustls::TlsStream<TcpStream>> {
    secure::Secure::new(&SecretKey::generate())?.connect((Ipv4Addr::LOCALHOST, port).into(), id).await
}

impl Engine {
    /// `port` is where this device can be found; another free one is used when it is taken.
    pub async fn start(
        key: SecretKey,
        mut me: Device,
        port: u16,
        visible: bool,
        offline: Option<far::Offline>,
        events: Events,
    ) -> Result<Arc<Self>> {
        me.id = key.public().to_string();
        let listener = match TcpListener::bind((Ipv4Addr::UNSPECIFIED, port)).await {
            Ok(listener) => listener,
            Err(_) => TcpListener::bind((Ipv4Addr::UNSPECIFIED, 0)).await?,
        };
        let real_port = listener.local_addr()?.port();
        let socket = match UdpSocket::bind((Ipv4Addr::UNSPECIFIED, real_port)).await {
            Ok(socket) => socket,
            Err(_) => UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).await?,
        };
        let _ = socket.set_broadcast(true);
        let socket = Arc::new(socket);
        let engine = Arc::new(Self {
            me: RwLock::new(me),
            secure: secure::Secure::new(&key)?,
            port: real_port,
            common_port: if port == 0 { real_port } else { port },
            events,
            nearby: Default::default(),
            look: Notify::new(),
            everywhere: AtomicBool::new(true),
            visible: AtomicBool::new(visible),
            jobs: Default::default(),
            next_job: AtomicU64::new(1),
            receiving: Default::default(),
            asked: Default::default(),
            strangers: Semaphore::new(64),
            web: Default::default(),
            socket: socket.clone(),
            tasks: Default::default(),
            offline,
        });
        let tasks = vec![
            tokio::spawn(engine.clone().listen_nearby(socket.clone())),
            tokio::spawn(engine.clone().ask_nearby(socket)),
            tokio::spawn(engine.clone().accept(listener)),
        ];
        engine.tasks.lock().unwrap().extend(tasks);
        Ok(engine)
    }

    pub async fn stop(&self) {
        self.say_bye(&self.socket).await;
        self.stop_web();
        for task in self.tasks.lock().unwrap().drain(..) {
            task.abort();
        }
        for job in self.jobs.lock().unwrap().values() {
            job.cancel();
        }
    }

    pub fn me(&self) -> Device {
        self.me.read().unwrap().clone()
    }

    pub fn id(&self) -> String {
        self.me.read().unwrap().id.clone()
    }

    pub fn rename(&self, name: String, mark: String) {
        {
            let mut me = self.me.write().unwrap();
            me.name = name;
            me.mark = mark;
        }
        self.look.notify_one();
    }

    pub(crate) fn new_job(&self, sending: bool, far: bool) -> Arc<Job> {
        let id = self.next_job.fetch_add(1, Ordering::Relaxed);
        let job = Job::new(id, sending, far, self.events.clone());
        self.jobs.lock().unwrap().insert(id, job.clone());
        job
    }

    pub fn job(&self, id: u64) -> Option<Arc<Job>> {
        self.jobs.lock().unwrap().get(&id).cloned()
    }

    /// Stops a transfer if it still runs, and forgets it.
    pub fn forget(&self, id: u64) {
        if let Some(job) = self.jobs.lock().unwrap().remove(&id) {
            job.cancel();
        }
    }

    /// Sends to a device on the same network.
    pub fn send(self: &Arc<Self>, to: String, sources: Vec<Source>, text: Option<String>) -> u64 {
        let job = self.new_job(true, false);
        let engine = self.clone();
        let id = job.id();
        tokio::spawn(async move {
            let end = engine.send_near(&job, &to, sources, text).await;
            transfer::finish(&job, end);
        });
        id
    }

    async fn send_near(
        &self,
        job: &Arc<Job>,
        to: &str,
        sources: Vec<Source>,
        text: Option<String>,
    ) -> End {
        let device = self.nearby.device(to);
        job.set(|s| s.peer = device);
        let items = match prepare(job, sources, &text).await {
            Ok(items) => items,
            Err(end) => return end,
        };
        let mut accepted = false;
        let mut last_contact = Instant::now();
        loop {
            let connection = tokio::select! {
                c = self.connect(to) => c,
                _ = job.cancelled() => return End::Cancelled,
            };
            match connection {
                Ok(stream) => {
                    let (mut r, mut w) = tokio::io::split(stream);
                    if !accepted {
                        job.set(|s| s.phase = Phase::Asking);
                    }
                    let end = transfer::send(
                        &mut r,
                        &mut w,
                        &self.me(),
                        items.clone(),
                        text.clone(),
                        job,
                        &mut accepted,
                    )
                    .await;
                    if end == End::Done {
                        job.set(|s| s.deliveries += 1);
                    }
                    if end != End::Lost || !accepted {
                        return end;
                    }
                    last_contact = Instant::now();
                }
                Err(e) if !accepted => return End::Failed(e.to_string()),
                Err(_) if last_contact.elapsed() > PATIENCE => return End::Lost,
                Err(_) => {}
            }
            job.set(|s| s.phase = Phase::Again);
            self.look_everywhere();
            tokio::select! {
                _ = sleep(Duration::from_millis(1500)) => {}
                _ = job.cancelled() => return End::Cancelled,
            }
        }
    }

    async fn connect(&self, to: &str) -> Result<tokio_rustls::TlsStream<TcpStream>> {
        let mut last = anyhow::anyhow!("not_reachable");
        for addr in self.nearby.addresses(to) {
            match self.secure.connect(addr, to).await {
                Ok(stream) => return Ok(stream),
                Err(e) => last = e,
            }
        }
        Err(last)
    }

    async fn accept(self: Arc<Self>, listener: TcpListener) {
        loop {
            match listener.accept().await {
                Ok((stream, addr)) => {
                    let engine = self.clone();
                    tokio::spawn(async move { engine.incoming(stream, addr).await });
                }
                Err(_) => sleep(Duration::from_millis(100)).await,
            }
        }
    }

    async fn incoming(self: Arc<Self>, stream: TcpStream, addr: SocketAddr) -> Option<()> {
        let door = self.strangers.try_acquire().ok()?;
        let (stream, id) = self.secure.accept(stream).await.ok()?;
        let (mut r, mut w) = tokio::io::split(stream);
        let first = timeout(Duration::from_secs(10), wire::read_message(&mut r)).await;
        let Ok(Ok(Message::Offer { mut from, files, text, transfer })) = first else {
            return None;
        };
        // What the device says about itself is only a name; who it is has been proven.
        from.id = id;
        let offer = Offer { from, files, text, transfer }.check()?;
        let key = offer_key(&offer);
        drop(door);

        let known = self.receiving.lock().unwrap().get(&key).cloned();
        let receiving = match known {
            Some(receiving) => receiving,
            None => {
                // Who hides is not asked. A transfer the user has agreed to goes on.
                let asking = match self.may_ask(addr.ip()) {
                    Some(asking) if self.visible.load(Ordering::Relaxed) => asking,
                    _ => {
                        let _ = wire::say(&mut w, &Message::Decline).await;
                        return None;
                    }
                };
                let job = self.new_job(false, false);
                show_offer(&job, &offer);
                let gone = async { drop(wire::read_message(&mut r).await) };
                let decision = decide(&job, gone).await;
                drop(asking);
                let folders = match decision {
                    // The same offer twice, and the user has said yes to the other one already.
                    Ok(_) if self.receiving.lock().unwrap().contains_key(&key) => {
                        transfer::finish(&job, End::Cancelled);
                        return None;
                    }
                    Ok(folders) => folders,
                    Err(end) => {
                        let message = match end {
                            End::Declined => Message::Decline,
                            _ => Message::Cancel,
                        };
                        let _ = wire::say(&mut w, &message).await;
                        transfer::finish(&job, end);
                        return None;
                    }
                };
                let receiving = Receiving::new(job, folders);
                let mut map = self.receiving.lock().unwrap();
                map.insert(key.clone(), receiving.clone());
                receiving
            }
        };
        let end = self.receive_once(&receiving, &mut r, &mut w, &offer).await;
        let try_number = receiving.tries.load(Ordering::Relaxed);
        if end == Some(End::Lost) {
            receiving.job.set(|s| s.phase = Phase::Again);
            tokio::select! {
                _ = sleep(PATIENCE) => {}
                _ = receiving.job.cancelled() => {}
            }
            if receiving.tries.load(Ordering::Relaxed) != try_number {
                return None;
            }
        }
        let end = match end? {
            End::Lost if receiving.job.is_cancelled() => End::Cancelled,
            end => end,
        };
        self.receiving.lock().unwrap().remove(&key);
        receiving.clean(&end).await;
        transfer::finish(&receiving.job, end);
        None
    }

    /// One try to receive. `None` when a newer connection has taken over.
    pub(crate) async fn receive_once<R, W>(
        &self,
        receiving: &Receiving,
        r: &mut R,
        w: &mut W,
        offer: &Offer,
    ) -> Option<End>
    where
        R: tokio::io::AsyncRead + Unpin,
        W: tokio::io::AsyncWrite + Unpin,
    {
        receiving.tries.fetch_add(1, Ordering::Relaxed);
        receiving.takeover.notify_waiters();
        let _ = receiving.offered.set((offer.from.id.clone(), offer.files.clone()));
        let takeover = receiving.takeover.notified();
        let work = async {
            let guard = receiving.gate.clone().lock_owned().await;
            let saver = disk::Saver::new(receiving.folders.clone());
            let finished = receiving.finished.clone();
            transfer::receive(r, w, offer, saver, finished, guard, &receiving.job).await
        };
        let end = tokio::select! {
            end = work => end,
            _ = takeover => return None,
        };
        if end == End::Done {
            let saved = transfer::saved(&receiving.finished);
            receiving.job.set(|s| s.saved = saved);
        }
        Some(end)
    }

    /// `None` when there are too many questions already.
    pub(crate) fn may_ask(self: &Arc<Self>, from: IpAddr) -> Option<Asking> {
        let mut all = self.asked.lock().unwrap();
        all.retain(|_, a| {
            a.times.retain(|t| t.elapsed() < OFTEN.1);
            a.open > 0 || !a.times.is_empty()
        });
        let open: usize = all.values().map(|a| a.open).sum();
        let asked = all.entry(from).or_default();
        if open >= OPEN_QUESTIONS || asked.open >= OPEN_FROM_ONE || asked.times.len() >= OFTEN.0 {
            return None;
        }
        asked.open += 1;
        asked.times.push(Instant::now());
        Some(Asking { engine: self.clone(), from })
    }
}

/// Lets the user decide. `gone` ends when the sender gave up or left.
pub(crate) async fn decide(job: &Job, gone: impl Future<Output = ()>) -> Result<Folders, End> {
    let answer = job.ask();
    tokio::select! {
        answer = answer => match answer {
            Ok(Some(folders)) => Ok(folders),
            _ => Err(End::Declined),
        },
        _ = job.cancelled() => Err(End::Declined),
        _ = gone => Err(End::Cancelled),
    }
}

pub(crate) fn show_offer(job: &Job, offer: &Offer) {
    job.set(|s| {
        s.peer = Some(offer.from.clone());
        s.count = offer.files.len();
        s.total = offer.files.iter().fold(0, |sum, f| f.size.saturating_add(sum));
        s.files = offer.files.iter()
            .map(|f| disk::FileInfo { name: disk::clean_name(&f.name), ..f.clone() })
            .collect();
        s.text = offer.text.clone();
    });
}

/// Lists the files on a thread of its own: a folder can hold thousands.
pub(crate) async fn prepare(
    job: &Arc<Job>,
    sources: Vec<Source>,
    text: &Option<String>,
) -> Result<Arc<Vec<Item>>, End> {
    if text.as_ref().is_some_and(|t| t.len() > transfer::MAX_TEXT) {
        return Err(End::Failed("text_too_long".into()));
    }
    let items = if sources.is_empty() && text.is_some() {
        vec![]
    } else {
        match tokio::task::spawn_blocking(move || disk::collect(&sources)).await {
            Ok(Ok(items)) => items,
            Ok(Err(e)) => return Err(End::Failed(e.to_string())),
            Err(_) => return Err(End::Failed("internal".into())),
        }
    };
    job.set(|s| {
        s.count = items.len();
        s.total = items.iter().map(|i| i.info.size).sum();
        s.files = items.iter().map(|i| i.info.clone()).collect();
        s.text = text.clone();
    });
    Ok(Arc::new(items))
}

/// The same device offering the same files.
fn offer_key(offer: &Offer) -> String {
    let content = serde_json::to_vec(&(&offer.from.id, &offer.transfer, &offer.files, &offer.text)).unwrap();
    blake3::hash(&content).to_hex().to_string()
}
