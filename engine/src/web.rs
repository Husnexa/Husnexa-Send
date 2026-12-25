//! For devices without the app: a page in the browser, on the same network.
//!
//! The link contains a random word. Only who has the link gets the files or can send some back.

use std::collections::HashMap;
use std::io::Write;
use std::net::{Ipv4Addr, SocketAddr};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::{Context, Result};
use axum::body::{Body, Bytes};
use axum::extract::{ConnectInfo, DefaultBodyLimit, Path, Query, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::Router;
use serde::Deserialize;
use tokio::sync::Notify;
use tokio_stream::{wrappers::ReceiverStream, StreamExt};

use crate::code::random_letters;
use crate::disk::{self, read_at, FileInfo, Folders, Item, Saver, Source};
use crate::job::{Job, Phase};
use crate::nearby::own_addresses;
use crate::transfer::{self, End, Offer};
use crate::wire::Device;
use crate::{show_offer, Engine};

const PAGE: &str = include_str!("page.html");
/// Nothing arrives for this long: the browser is gone.
const SILENCE: Duration = Duration::from_secs(60);

pub struct Web {
    task: tokio::task::JoinHandle<()>,
    shared: Arc<Shared>,
}

struct Shared {
    word: String,
    items: Vec<Item>,
    name: String,
    engine: Arc<Engine>,
    uploads: Mutex<HashMap<String, Arc<Upload>>>,
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

fn size(bytes: u64) -> String {
    let mut value = bytes as f64;
    for unit in ["B", "KB", "MB", "GB"] {
        if value < 1000.0 {
            return if unit == "B" { format!("{value} B") } else { format!("{value:.1} {unit}") };
        }
        value /= 1000.0;
    }
    format!("{value:.1} TB")
}

fn page(shared: &Shared) -> String {
    let rows: String = shared
        .items
        .iter()
        .enumerate()
        .map(|(i, item)| {
            let name = escape(&item.info.name);
            let size = size(item.info.size);
            format!("<a class=file href=\"{}/{i}\" download><b>{name}</b><span>{size}</span></a>", shared.word)
        })
        .collect();
    PAGE.replace("{{word}}", &shared.word)
        .replace("{{give}}", if shared.items.is_empty() { "hidden" } else { "" })
        .replace("{{name}}", &escape(&shared.name))
        .replace("{{files}}", &rows)
}

async fn show(State(shared): State<Arc<Shared>>, Path(word): Path<String>) -> Response {
    if word != shared.word {
        return StatusCode::NOT_FOUND.into_response();
    }
    let headers = [
        (header::CONTENT_TYPE, "text/html; charset=utf-8"),
        (header::REFERRER_POLICY, "no-referrer"),
        (header::CACHE_CONTROL, "no-store"),
    ];
    (headers, page(&shared)).into_response()
}

/// `bytes=5-` or `bytes=5-9`, so that a browser can continue a download.
fn range(headers: &HeaderMap, size: u64) -> Option<(u64, u64)> {
    let text = headers.get(header::RANGE)?.to_str().ok()?.strip_prefix("bytes=")?;
    let (from, to) = text.split_once('-')?;
    let from = from.parse().ok()?;
    let to = if to.is_empty() { size.checked_sub(1)? } else { to.parse().ok()? };
    (from <= to && to < size).then_some((from, to + 1))
}

async fn give(
    State(shared): State<Arc<Shared>>,
    Path((word, index)): Path<(String, usize)>,
    headers: HeaderMap,
) -> Response {
    let item = match shared.items.get(index) {
        Some(item) if word == shared.word => item.clone(),
        _ => return StatusCode::NOT_FOUND.into_response(),
    };
    let part = range(&headers, item.info.size);
    let (from, to) = part.unwrap_or((0, item.info.size));
    let Ok(file) = item.open() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let (tx, rx) = tokio::sync::mpsc::channel::<std::io::Result<Bytes>>(4);
    tokio::task::spawn_blocking(move || {
        let mut at = from;
        while at < to {
            let mut buffer = vec![0; (256 * 1024).min((to - at) as usize)];
            let result = match read_at(&file, &mut buffer, at) {
                Ok(0) => Err(std::io::ErrorKind::UnexpectedEof.into()),
                Ok(n) => {
                    at += n as u64;
                    buffer.truncate(n);
                    Ok(Bytes::from(buffer))
                }
                Err(e) => Err(e),
            };
            let failed = result.is_err();
            if tx.blocking_send(result).is_err() || failed {
                return;
            }
        }
    });
    let name = item.info.name.rsplit('/').next().unwrap_or("file");
    let name = percent_encoding::utf8_percent_encode(name, percent_encoding::NON_ALPHANUMERIC);
    let mut response = Response::new(Body::from_stream(ReceiverStream::new(rx)));
    let head = response.headers_mut();
    let mut set = |name, value: String| {
        if let Ok(value) = HeaderValue::from_str(&value) {
            head.insert(name, value);
        }
    };
    set(header::CONTENT_TYPE, "application/octet-stream".into());
    set(header::CONTENT_LENGTH, (to - from).to_string());
    set(header::ACCEPT_RANGES, "bytes".into());
    set(header::CONTENT_DISPOSITION, format!("attachment; filename*=UTF-8''{name}"));
    if part.is_some() {
        set(header::CONTENT_RANGE, format!("bytes {from}-{}/{}", to - 1, item.info.size));
        *response.status_mut() = StatusCode::PARTIAL_CONTENT;
    }
    response
}

/// Files that a browser wants to give. Nothing is taken before the user has said yes, and then only these files.
struct Upload {
    job: Arc<Job>,
    files: Vec<FileInfo>,
    folders: Folders,
    slots: Mutex<Vec<Slot>>,
    changed: Notify,
}

#[derive(Clone)]
enum Slot {
    Open,
    Busy,
    Saved(PathBuf),
    Failed,
}

/// The browser was closed while the user was thinking.
struct Leaving(Arc<Job>);

impl Drop for Leaving {
    fn drop(&mut self) {
        if self.0.phase() == Phase::Decide {
            transfer::finish(&self.0, End::Cancelled);
        }
    }
}

/// The browser says what it wants to give and gets a word for the uploads when the user agrees.
async fn ask(
    State(shared): State<Arc<Shared>>,
    Path(word): Path<String>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    if word != shared.word {
        return StatusCode::NOT_FOUND.into_response();
    }
    let Ok(mut files) = serde_json::from_slice::<Vec<FileInfo>>(&body) else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    for file in &mut files {
        // One name, no folders: the page only sends single files.
        file.name = file.name.replace(['/', '\\'], "_");
    }
    let agent = headers.get(header::USER_AGENT).and_then(|v| v.to_str().ok()).unwrap_or("");
    let from = Device {
        name: "Browser".into(),
        model: addr.ip().to_string(),
        kind: if agent.contains("Mobi") { "phone" } else { "pc" }.into(),
        ..Default::default()
    };
    let offer = Offer { from, files, text: None, transfer: String::new() };
    let Some(offer) = offer.check() else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    let Some(asking) = shared.engine.may_ask(addr.ip()) else {
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    };
    let job = shared.engine.new_job(false, false);
    show_offer(&job, &offer);
    let leaving = Leaving(job.clone());
    let decision = crate::decide(&job, std::future::pending()).await;
    drop(asking);
    let folders = match decision {
        Ok(folders) => folders,
        Err(end) => {
            transfer::finish(&job, end);
            return StatusCode::FORBIDDEN.into_response();
        }
    };
    job.begin(0);
    drop(leaving);
    let saver = Saver::new(folders.clone());
    let left: Vec<_> = offer.files.iter().map(|f| (f, f.size)).collect();
    if saver.prepare().is_ok() && !saver.has_room(&left) {
        saver.tidy();
        transfer::finish(&job, End::Failed("disk_full".into()));
        return StatusCode::INSUFFICIENT_STORAGE.into_response();
    }
    let slots = Mutex::new(vec![Slot::Open; offer.files.len()]);
    let upload = Arc::new(Upload { job, files: offer.files, folders, slots, changed: Notify::new() });
    let token = random_letters(16);
    shared.uploads.lock().unwrap().insert(token.clone(), upload.clone());
    tokio::spawn(watch(shared, token.clone(), upload));
    token.into_response()
}

/// Ends the transfer when everything is here, and when the browser has fallen silent.
async fn watch(shared: Arc<Shared>, token: String, upload: Arc<Upload>) {
    let mut before = u64::MAX;
    let end = loop {
        let slots = upload.slots.lock().unwrap().clone();
        if !slots.iter().any(|s| matches!(s, Slot::Open | Slot::Busy)) {
            let saved: Vec<_> = slots
                .iter()
                .filter_map(|s| if let Slot::Saved(path) = s { Some(path.clone()) } else { None })
                .collect();
            let complete = saved.len() == slots.len();
            upload.job.set(|s| s.saved = saved);
            break if complete { End::Done } else { End::Lost };
        }
        tokio::select! {
            _ = upload.changed.notified() => {}
            _ = upload.job.cancelled() => break End::Cancelled,
            _ = tokio::time::sleep(SILENCE) => {
                let done = upload.job.done();
                if done == before {
                    break End::Lost;
                }
                before = done;
            }
        }
    };
    shared.uploads.lock().unwrap().remove(&token);
    transfer::finish(&upload.job, end);
}

#[derive(Deserialize)]
struct Place {
    token: String,
    index: usize,
}

async fn take(
    State(shared): State<Arc<Shared>>,
    Path(word): Path<String>,
    Query(place): Query<Place>,
    headers: HeaderMap,
    body: Body,
) -> Response {
    let upload = shared.uploads.lock().unwrap().get(&place.token).cloned();
    let upload = match upload {
        Some(upload) if word == shared.word && place.index < upload.files.len() => upload,
        _ => return StatusCode::NOT_FOUND.into_response(),
    };
    let info = &upload.files[place.index];
    let size = headers.get(header::CONTENT_LENGTH).and_then(|v| v.to_str().ok()?.parse().ok());
    if size != Some(info.size) {
        return StatusCode::BAD_REQUEST.into_response();
    }
    {
        let mut slots = upload.slots.lock().unwrap();
        if !matches!(slots[place.index], Slot::Open) {
            return StatusCode::CONFLICT.into_response();
        }
        slots[place.index] = Slot::Busy;
    }
    // Also when the browser leaves in the middle and nobody runs the rest of this function.
    let mut result = Outcome { upload: upload.clone(), index: place.index, slot: Slot::Failed };
    match save(&upload, info.clone(), body).await {
        Ok(path) => {
            result.slot = Slot::Saved(path);
            StatusCode::OK.into_response()
        }
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, format!("{e:#}")).into_response(),
    }
}

struct Outcome {
    upload: Arc<Upload>,
    index: usize,
    slot: Slot,
}

impl Drop for Outcome {
    fn drop(&mut self) {
        self.upload.slots.lock().unwrap()[self.index] = self.slot.clone();
        self.upload.changed.notify_one();
    }
}

async fn save(upload: &Upload, info: FileInfo, body: Body) -> Result<PathBuf> {
    let saver = Saver::new(upload.folders.clone());
    // Uploads start from the beginning every time, so each gets a part of its own.
    let part = saver.claim(&random_letters(16), &info);
    let (tx, mut rx) = tokio::sync::mpsc::channel::<Bytes>(8);
    let (name, size) = (info.name.clone(), info.size);
    let writer = tokio::task::spawn_blocking(move || -> Result<PathBuf> {
        saver.prepare()?;
        let result = (|| {
            let mut file = std::fs::File::create(part.path())?;
            let mut written = 0;
            while let Some(data) = rx.blocking_recv() {
                written += data.len() as u64;
                anyhow::ensure!(written <= size, "bad_message");
                file.write_all(&data)?;
            }
            anyhow::ensure!(written == size, "lost");
            drop(file);
            saver.finish(part.path(), &info)
        })();
        if result.is_err() {
            let _ = std::fs::remove_file(part.path());
        }
        drop(part);
        saver.tidy();
        result
    });
    let mut stream = body.into_data_stream();
    loop {
        let data = tokio::select! {
            data = tokio::time::timeout(SILENCE, stream.next()) => data,
            _ = upload.job.cancelled() => break,
        };
        let Ok(Some(Ok(data))) = data else { break };
        let bytes = data.len() as u64;
        if tx.send(data).await.is_err() {
            break;
        }
        upload.job.moved(bytes, &name);
    }
    drop(tx);
    writer.await?
}

impl Engine {
    /// Opens the page and returns its links, the most likely one first.
    pub async fn start_web(
        self: &Arc<Self>,
        sources: Vec<Source>,
        port: u16,
    ) -> Result<Vec<String>> {
        self.stop_web();
        let items = if sources.is_empty() {
            vec![]
        } else {
            tokio::task::spawn_blocking(move || disk::collect(&sources)).await??
        };
        let word = random_letters(8).to_ascii_lowercase();
        let shared = Arc::new(Shared {
            word: word.clone(),
            items,
            name: self.me().name,
            engine: self.clone(),
            uploads: Default::default(),
        });
        let listener = match tokio::net::TcpListener::bind((Ipv4Addr::UNSPECIFIED, port)).await {
            Ok(listener) => listener,
            Err(_) => tokio::net::TcpListener::bind((Ipv4Addr::UNSPECIFIED, 0)).await?,
        };
        let port = listener.local_addr().context("no_network")?.port();
        let router = Router::new()
            .route("/{word}", get(show))
            .route("/{word}/{index}", get(give))
            .route("/{word}/ask", post(ask).layer(DefaultBodyLimit::max(4 * 1024 * 1024)))
            .route("/{word}/send", post(take))
            .with_state(shared.clone())
            .into_make_service_with_connect_info::<SocketAddr>();
        let task = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });
        *self.web.lock().unwrap() = Some(Web { task, shared });
        let links: Vec<_> = own_addresses()
            .into_iter()
            .map(|ip| format!("http://{}/{word}", SocketAddr::from((ip, port))))
            .collect();
        anyhow::ensure!(!links.is_empty(), "no_network");
        Ok(links)
    }

    pub fn stop_web(&self) {
        if let Some(web) = self.web.lock().unwrap().take() {
            web.task.abort();
            for upload in web.shared.uploads.lock().unwrap().values() {
                upload.job.cancel();
            }
        }
    }
}
