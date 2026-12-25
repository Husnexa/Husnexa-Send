//! One transfer as the app sees it.

use std::collections::{HashMap, VecDeque};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde::Serialize;
use tokio::sync::{oneshot, watch};

use crate::code::random_letters;
use crate::disk::{FileInfo, Folders};
use crate::wire::Device;
use crate::Events;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    /// Looking for the other device.
    Connecting,
    /// Sending far away: the code is ready.
    Code,
    /// Waiting for the user of the other device.
    Asking,
    /// Receiving: this user has to decide.
    Decide,
    Moving,
    /// The connection broke, another try is on its way.
    Again,
    Done,
    Declined,
    Cancelled,
    Failed,
}

impl Phase {
    pub fn is_over(self) -> bool {
        use Phase::*;
        matches!(self, Done | Declined | Cancelled | Failed)
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct State {
    pub event: &'static str,
    pub id: u64,
    pub sending: bool,
    pub far: bool,
    pub phase: Phase,
    pub peer: Option<Device>,
    pub count: usize,
    pub total: u64,
    pub done: u64,
    /// Bytes per second over the last seconds.
    pub speed: u64,
    pub file: String,
    pub code: Option<String>,
    pub text: Option<String>,
    /// False when the data takes the way through a relay.
    pub direct: Option<bool>,
    pub error: Option<String>,
    /// How often everything has arrived somewhere.
    pub deliveries: u32,
    /// Only sent along when the phase changes.
    pub files: Vec<FileInfo>,
    pub saved: Vec<PathBuf>,
}

struct Inner {
    state: State,
    last_event: Instant,
    marks: VecDeque<(Instant, u64)>,
    answer: Option<oneshot::Sender<Option<Folders>>>,
}

pub struct Job {
    /// Tells two transfers of the same files apart.
    pub token: String,
    /// How much of each file has gone out, so that a broken transfer goes on without reading everything again.
    pub sent: Mutex<HashMap<usize, u64>>,
    inner: Mutex<Inner>,
    cancel: watch::Sender<bool>,
    events: Events,
}

const QUIET: Duration = Duration::from_millis(120);
const SPEED_OVER: Duration = Duration::from_secs(3);

impl Job {
    pub fn new(id: u64, sending: bool, far: bool, events: Events) -> Arc<Self> {
        Arc::new(Self {
            token: random_letters(16),
            sent: Default::default(),
            inner: Mutex::new(Inner {
                state: State {
                    event: "job",
                    id,
                    sending,
                    far,
                    phase: Phase::Connecting,
                    peer: None,
                    count: 0,
                    total: 0,
                    done: 0,
                    speed: 0,
                    file: String::new(),
                    code: None,
                    text: None,
                    direct: None,
                    error: None,
                    deliveries: 0,
                    files: vec![],
                    saved: vec![],
                },
                last_event: Instant::now(),
                marks: VecDeque::new(),
                answer: None,
            }),
            cancel: watch::channel(false).0,
            events,
        })
    }

    /// Changes the state and tells the app at once, with the list of files.
    pub fn set(&self, change: impl FnOnce(&mut State)) {
        let mut inner = self.inner.lock().unwrap();
        if inner.state.phase.is_over() {
            return;
        }
        change(&mut inner.state);
        inner.last_event = Instant::now();
        (self.events)(serde_json::to_string(&inner.state).unwrap());
    }

    pub fn id(&self) -> u64 {
        self.inner.lock().unwrap().state.id
    }

    pub fn state(&self) -> State {
        self.inner.lock().unwrap().state.clone()
    }

    pub fn phase(&self) -> Phase {
        self.inner.lock().unwrap().state.phase
    }

    pub fn done(&self) -> u64 {
        self.inner.lock().unwrap().state.done
    }

    pub fn begin(&self, done: u64) {
        self.inner.lock().unwrap().marks.clear();
        self.set(|s| {
            s.phase = Phase::Moving;
            s.done = done;
            s.speed = 0;
        });
    }

    /// Progress. The app hears about it only a few times per second.
    pub fn moved(&self, bytes: u64, file: &str) {
        let now = Instant::now();
        let mut inner = self.inner.lock().unwrap();
        inner.state.done += bytes;
        if now - inner.last_event < QUIET || inner.state.phase != Phase::Moving {
            return;
        }
        inner.last_event = now;
        let done = inner.state.done;
        inner.marks.push_back((now, done));
        while inner.marks.len() > 2 && now - inner.marks[0].0 > SPEED_OVER {
            inner.marks.pop_front();
        }
        let (then, before) = inner.marks[0];
        let time = (now - then).as_secs_f64();
        if time > 0.2 {
            inner.state.speed = (done.saturating_sub(before) as f64 / time) as u64;
        }
        inner.state.file = file.to_string();
        let files = std::mem::take(&mut inner.state.files);
        let text = serde_json::to_string(&inner.state).unwrap();
        inner.state.files = files;
        (self.events)(text);
    }

    /// Asks the user. `None` means no.
    pub fn ask(&self) -> oneshot::Receiver<Option<Folders>> {
        let (tx, rx) = oneshot::channel();
        self.inner.lock().unwrap().answer = Some(tx);
        self.set(|s| s.phase = Phase::Decide);
        rx
    }

    pub fn answer(&self, folders: Option<Folders>) {
        if let Some(tx) = self.inner.lock().unwrap().answer.take() {
            let _ = tx.send(folders);
        }
    }

    pub fn cancel(&self) {
        self.cancel.send_replace(true);
    }

    pub fn is_cancelled(&self) -> bool {
        *self.cancel.borrow()
    }

    pub async fn cancelled(&self) {
        let _ = self.cancel.subscribe().wait_for(|c| *c).await;
    }
}
