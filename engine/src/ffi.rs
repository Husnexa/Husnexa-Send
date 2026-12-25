//! What the app calls. Everything is JSON in UTF-8; text that comes from here is freed with `hx_free`.

use std::ffi::{c_char, CStr, CString};
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::Duration;

use anyhow::{Context, Result};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::{clear_parts, is_signed, load_key, KEEP_PARTS, own_addresses, Code, Device, Engine, Folders, Source, PORT};

static RUNTIME: LazyLock<tokio::runtime::Runtime> = LazyLock::new(|| {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(4)
        .thread_name("husnexa")
        .enable_all()
        .build()
        .expect("runtime")
});
static ENGINE: Mutex<Option<Arc<Engine>>> = Mutex::new(None);

type Callback = extern "C" fn(*mut c_char);
static CALLBACK: Mutex<Option<Callback>> = Mutex::new(None);

#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
enum Command {
    Start {
        /// Private folder for the key.
        home: PathBuf,
        me: Device,
        #[serde(default = "default_port")]
        port: u16,
        visible: bool,
    },
    Stop,
    Rename { name: String, mark: String },
    Visible { visible: bool },
    /// Look at every address of the network.
    Look,
    /// A device the user typed, `192.168.1.7` or with a port.
    Address { address: String },
    Send {
        to: String,
        #[serde(default)]
        files: Vec<Source>,
        #[serde(default)]
        text: Option<String>,
    },
    SendFar {
        #[serde(default)]
        files: Vec<Source>,
        #[serde(default)]
        text: Option<String>,
    },
    ReceiveFar { code: String },
    /// Whether the text holds a code.
    Code { text: String },
    /// Yes with folders, no without.
    Answer {
        job: u64,
        #[serde(default)]
        folders: Option<Folders>,
    },
    Cancel { job: u64 },
    Forget { job: u64 },
    WebStart {
        #[serde(default)]
        files: Vec<Source>,
    },
    WebStop,
    Addresses,
    /// Removes unfinished files: those nobody has continued for days, or all when the folder is not used any more.
    Tidy {
        folder: PathBuf,
        #[serde(default)]
        all: bool,
    },
    /// Whether a downloaded version of the app comes from its maker.
    Signed { file: PathBuf, signature: String },
}

/// Every picked file is an open file. Older phones allow only 1024 unless an app asks for more.
#[cfg(unix)]
fn allow_many_files() {
    let mut limit = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
    unsafe {
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut limit) == 0 {
            limit.rlim_cur = limit.rlim_max;
            libc::setrlimit(libc::RLIMIT_NOFILE, &limit);
        }
    }
}

fn default_port() -> u16 {
    PORT
}

fn event(text: String) {
    let callback = *CALLBACK.lock().unwrap();
    if let (Some(callback), Ok(text)) = (callback, CString::new(text)) {
        callback(text.into_raw());
    }
}

fn engine() -> Result<Arc<Engine>> {
    ENGINE.lock().unwrap().clone().context("not_started")
}

fn run(command: Command) -> Result<Value> {
    Ok(match command {
        Command::Start { home, me, port, visible } => {
            let mut current = ENGINE.lock().unwrap();
            // The window may have been opened again while the engine kept running.
            if let Some(engine) = &*current {
                engine.rename(me.name, me.mark);
                engine.visible.store(visible, Ordering::Relaxed);
                engine.tell_again();
                return Ok(json!({ "id": engine.id(), "port": engine.port }));
            }
            #[cfg(unix)]
            allow_many_files();
            let key = load_key(&home)?;
            let start = Engine::start(key, me, port, visible, None, Arc::new(event));
            let engine = RUNTIME.block_on(start)?;
            let answer = json!({ "id": engine.id(), "port": engine.port });
            *current = Some(engine);
            answer
        }
        Command::Stop => {
            let engine = ENGINE.lock().unwrap().take();
            if let Some(engine) = engine {
                RUNTIME.block_on(engine.stop());
            }
            Value::Null
        }
        Command::Rename { name, mark } => {
            engine()?.rename(name, mark);
            Value::Null
        }
        Command::Visible { visible } => {
            engine()?.visible.store(visible, Ordering::Relaxed);
            Value::Null
        }
        Command::Look => {
            engine()?.look_everywhere();
            Value::Null
        }
        Command::Address { address } => {
            let address = address.trim();
            let addr: SocketAddr = address
                .parse()
                .or_else(|_| address.parse().map(|ip| SocketAddr::new(ip, PORT)))
                .ok()
                .context("bad_address")?;
            engine()?.add_address(addr);
            Value::Null
        }
        Command::Send { to, files, text } => {
            let _in = RUNTIME.enter();
            json!(engine()?.send(to, files, text))
        }
        Command::SendFar { files, text } => {
            let _in = RUNTIME.enter();
            json!(engine()?.send_far(files, text))
        }
        Command::ReceiveFar { code } => {
            let code = Code::find(&code).context("bad_code")?;
            let _in = RUNTIME.enter();
            json!(engine()?.receive_far(code))
        }
        Command::Code { text } => json!(Code::find(&text).map(|c| c.to_string())),
        Command::Answer { job, folders } => {
            if let Some(job) = engine()?.job(job) {
                job.answer(folders);
            }
            Value::Null
        }
        Command::Cancel { job } => {
            if let Some(job) = engine()?.job(job) {
                job.cancel();
            }
            Value::Null
        }
        Command::Forget { job } => {
            engine()?.forget(job);
            Value::Null
        }
        Command::WebStart { files } => {
            let engine = engine()?;
            json!(RUNTIME.block_on(engine.start_web(files, PORT + 1))?)
        }
        Command::WebStop => {
            engine()?.stop_web();
            Value::Null
        }
        Command::Addresses => json!(own_addresses()),
        Command::Tidy { folder, all } => {
            clear_parts(&folder, if all { Duration::ZERO } else { KEEP_PARTS });
            Value::Null
        }
        Command::Signed { file, signature } => json!(is_signed(&file, &signature)?),
    })
}

/// Sets who hears about devices and transfers. The function may be called from any thread.
#[no_mangle]
pub extern "C" fn hx_listen(callback: Option<Callback>) {
    *CALLBACK.lock().unwrap() = callback;
}

/// Returns `{"ok": …}` or `{"error": "…"}`.
///
/// # Safety
/// `command` must be a valid text that ends with a zero byte.
#[no_mangle]
pub unsafe extern "C" fn hx_do(command: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        anyhow::ensure!(!command.is_null(), "bad_command");
        let text = unsafe { CStr::from_ptr(command) }.to_str()?;
        run(serde_json::from_str(text)?)
    });
    let answer = match result {
        Ok(Ok(value)) => json!({ "ok": value }),
        Ok(Err(e)) => json!({ "error": e.to_string() }),
        Err(_) => json!({ "error": "internal" }),
    };
    CString::new(answer.to_string()).unwrap_or_default().into_raw()
}

/// # Safety
/// `text` must come from this library and be freed only once.
#[no_mangle]
pub unsafe extern "C" fn hx_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}
