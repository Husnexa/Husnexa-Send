//! Two engines on this computer send to each other for real.

use std::collections::HashMap;
use std::fs;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use husnexa_engine::{far, Code, Device, Engine, Folders, Phase, Source, State};
use iroh::SecretKey;
use serde_json::Value;

struct Side {
    engine: Arc<Engine>,
    events: Arc<Mutex<Vec<Value>>>,
}

async fn side(name: &str, offline: Option<far::Offline>) -> Side {
    let events = Arc::new(Mutex::new(vec![]));
    let sink = events.clone();
    let me = Device { name: name.into(), kind: "pc".into(), ..Default::default() };
    let engine = Engine::start(
        SecretKey::generate(),
        me,
        0,
        true,
        offline,
        Arc::new(move |text| sink.lock().unwrap().push(serde_json::from_str(&text).unwrap())),
    )
    .await
    .unwrap();
    Side { engine, events }
}

impl Side {
    fn incoming(&self) -> Option<u64> {
        let events = self.events.lock().unwrap();
        let ask = events.iter().rev().find(|e| e["phase"] == "decide")?;
        ask["id"].as_u64()
    }
    fn state(&self, job: u64) -> State {
        self.engine.job(job).unwrap().state()
    }
    async fn over(&self, job: u64) -> State {
        until(|| self.state(job).phase.is_over()).await;
        self.state(job)
    }
    async fn asked(&self) -> u64 {
        until(|| self.incoming().is_some_and(|j| self.state(j).phase == Phase::Decide)).await;
        self.incoming().unwrap()
    }
    fn knows(&self, other: &Side) -> bool {
        let events = self.events.lock().unwrap();
        let last = events.iter().rev().find(|e| e["event"] == "devices");
        last.is_some_and(|e| {
            e["devices"].as_array().unwrap().iter().any(|d| d["id"] == other.engine.id())
        })
    }
}

async fn until(ready: impl Fn() -> bool) {
    let start = Instant::now();
    while !ready() {
        assert!(start.elapsed() < Duration::from_secs(25), "took too long");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

async fn meet(a: &Side, b: &Side) {
    a.engine.add_address(format!("127.0.0.1:{}", b.engine.port).parse().unwrap());
    until(|| a.knows(b) && b.knows(a)).await;
}

fn source(path: &Path) -> Source {
    serde_json::from_value(serde_json::json!({ "path": path })).unwrap()
}

fn folder(path: &Path) -> Folders {
    Folders { main: path.into(), kinds: HashMap::new() }
}

fn noise(len: usize) -> Vec<u8> {
    let mut x = 88172645463325252u64;
    (0..len.div_ceil(8))
        .flat_map(|_| {
            x ^= x << 13;
            x ^= x >> 7;
            x ^= x << 17;
            x.to_le_bytes()
        })
        .take(len)
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn nearby_files_folders_and_text() {
    let dir = tempfile::tempdir().unwrap();
    let (from, to) = (dir.path().join("from"), dir.path().join("to"));
    fs::create_dir_all(from.join("Trip/Day 1")).unwrap();
    let big = noise(5_000_001);
    fs::write(from.join("big.bin"), &big).unwrap();
    fs::write(from.join("empty.txt"), "").unwrap();
    fs::write(from.join("Trip/Day 1/تصویر.jpg"), "photo").unwrap();
    let (a, b) = (side("Shaheen", None).await, side("Markhor", None).await);
    meet(&a, &b).await;

    let files = || vec![source(&from.join("big.bin")), source(&from.join("empty.txt")), source(&from.join("Trip"))];
    let job = a.engine.send(b.engine.id(), files(), Some("salaam".into()));
    let ask = b.asked().await;
    let state = b.state(ask);
    assert_eq!(state.peer.as_ref().unwrap().id, a.engine.id());
    assert_eq!(state.peer.unwrap().name, "Shaheen");
    assert_eq!((state.count, state.total), (3, 5_000_006));
    assert_eq!(state.text.as_deref(), Some("salaam"));
    assert!(!to.exists(), "nothing may be written before the answer");
    b.engine.job(ask).unwrap().answer(Some(folder(&to)));
    assert_eq!(a.over(job).await.phase, Phase::Done);
    let state = b.over(ask).await;
    assert_eq!(state.phase, Phase::Done, "{:?}", state.error);
    assert_eq!(state.saved.len(), 3);
    assert!(fs::read(to.join("big.bin")).unwrap() == big);
    assert_eq!(fs::read(to.join("empty.txt")).unwrap(), b"");
    assert_eq!(fs::read(to.join("Trip/Day 1/تصویر.jpg")).unwrap(), b"photo");
    assert!(!to.join(".husnexa").exists());

    // The same files again: nothing travels and nothing is doubled.
    let job = a.engine.send(b.engine.id(), files(), None);
    until(|| b.incoming() != Some(ask)).await;
    let again = b.asked().await;
    b.engine.job(again).unwrap().answer(Some(folder(&to)));
    assert_eq!(a.over(job).await.phase, Phase::Done);
    assert_eq!(b.over(again).await.phase, Phase::Done);
    assert_eq!(fs::read_dir(&to).unwrap().count(), 3);

    // No.
    let job = a.engine.send(b.engine.id(), files(), None);
    until(|| b.incoming() != Some(again)).await;
    let third = b.asked().await;
    b.engine.job(third).unwrap().answer(None);
    assert_eq!(a.over(job).await.phase, Phase::Declined);

    // The sender changes their mind while the other one thinks.
    let job = a.engine.send(b.engine.id(), vec![], Some("oops".into()));
    until(|| b.incoming() != Some(third)).await;
    let fourth = b.asked().await;
    a.engine.job(job).unwrap().cancel();
    assert_eq!(a.over(job).await.phase, Phase::Cancelled);
    assert_eq!(b.over(fourth).await.phase, Phase::Cancelled);

    b.engine.stop().await;
    until(|| !a.knows(&b)).await;
}

/// Passes everything on until it is told to break.
fn fragile(target: u16, limit: usize) -> (u16, Arc<AtomicBool>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let broke = Arc::new(AtomicBool::new(false));
    let flag = broke.clone();
    std::thread::spawn(move || {
        for client in listener.incoming() {
            let client = client.unwrap();
            let server = TcpStream::connect(("127.0.0.1", target)).unwrap();
            let pump = |mut from: TcpStream, mut to: TcpStream, flag: Arc<AtomicBool>, limit: usize| {
                std::thread::spawn(move || {
                    let mut buffer = [0; 65536];
                    let mut sum = 0;
                    while let Ok(n @ 1..) = from.read(&mut buffer) {
                        sum += n;
                        if sum > limit && !flag.swap(true, Ordering::SeqCst) {
                            break;
                        }
                        if to.write_all(&buffer[..n]).is_err() {
                            break;
                        }
                    }
                    let _ = from.shutdown(std::net::Shutdown::Both);
                    let _ = to.shutdown(std::net::Shutdown::Both);
                });
            };
            let (c, s) = (client.try_clone().unwrap(), server.try_clone().unwrap());
            pump(client, server, flag.clone(), limit);
            pump(s, c, flag.clone(), usize::MAX);
        }
    });
    (port, broke)
}

#[tokio::test(flavor = "multi_thread")]
async fn a_broken_connection_goes_on_by_itself() {
    let dir = tempfile::tempdir().unwrap();
    let data = noise(60_000_000);
    fs::write(dir.path().join("film.mp4"), &data).unwrap();
    let to = dir.path().join("to");
    let (a, b) = (side("A", None).await, side("B", None).await);
    let (port, broke) = fragile(b.engine.port, 25_000_000);
    // A reaches B only through the fragile way.
    let udp = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
    let here = serde_json::json!({ "husnexa": 1, "say": "here", "port": port, "from": b.engine.me() });
    udp.send_to(here.to_string().as_bytes(), ("127.0.0.1", a.engine.port)).unwrap();
    until(|| a.knows(&b)).await;

    let job = a.engine.send(b.engine.id(), vec![source(&dir.path().join("film.mp4"))], None);
    let ask = b.asked().await;
    b.engine.job(ask).unwrap().answer(Some(folder(&to)));
    assert_eq!(a.over(job).await.phase, Phase::Done);
    assert_eq!(b.over(ask).await.phase, Phase::Done);
    assert!(broke.load(Ordering::SeqCst));
    assert!(fs::read(to.join("film.mp4")).unwrap() == data);
    let phases: Vec<_> = b.events.lock().unwrap().iter().map(|e| e["phase"].clone()).collect();
    assert_eq!(phases.iter().filter(|p| *p == "decide").count(), 1, "asked only once");
    assert!(phases.iter().any(|p| p == "again"));
    let resumed = b.events.lock().unwrap().iter()
        .skip_while(|e| e["phase"] != "again")
        .find(|e| e["phase"] == "moving")
        .and_then(|e| e["done"].as_u64())
        .unwrap();
    assert!(resumed > 10_000_000, "started again at {resumed}");
}

#[tokio::test(flavor = "multi_thread")]
async fn cancel_while_moving_and_a_false_device() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("x.bin");
    fs::File::create(&file).unwrap().set_len(4_000_000_000).unwrap();
    let (a, b, c) = (side("A", None).await, side("B", None).await, side("C", None).await);
    meet(&a, &b).await;
    for sender_stops in [true, false] {
        let before = b.incoming();
        let job = a.engine.send(b.engine.id(), vec![source(&file)], None);
        until(|| b.incoming() != before).await;
        let ask = b.asked().await;
        b.engine.job(ask).unwrap().answer(Some(folder(&dir.path().join("to"))));
        until(|| b.state(ask).done > 1_000_000).await;
        if sender_stops { a.engine.job(job) } else { b.engine.job(ask) }.unwrap().cancel();
        assert_eq!(a.over(job).await.phase, Phase::Cancelled);
        assert_eq!(b.over(ask).await.phase, Phase::Cancelled);
        assert!(!dir.path().join("to/.husnexa").exists(), "half a file was left");
    }
    // C says that it is somebody else, at its own address.
    let fake = SecretKey::generate().public().to_string();
    let udp = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
    let mut from = c.engine.me();
    from.id = fake.clone();
    let here = serde_json::json!({ "husnexa": 1, "say": "here", "port": c.engine.port, "from": from });
    udp.send_to(here.to_string().as_bytes(), ("127.0.0.1", a.engine.port)).unwrap();
    tokio::time::sleep(Duration::from_millis(200)).await;
    let job = a.engine.send(fake, vec![], Some("secret".into()));
    let state = a.over(job).await;
    assert_eq!(state.error.as_deref(), Some("wrong_device"));
    assert_eq!(c.incoming(), None);
}

#[tokio::test(flavor = "multi_thread")]
async fn far_away_with_a_code() {
    let dir = tempfile::tempdir().unwrap();
    let data = noise(20_000_000);
    fs::write(dir.path().join("a.bin"), &data).unwrap();
    let to = dir.path().join("to");
    let place = far::Offline::default();
    let (a, b) = (side("A", Some(place.clone())).await, side("B", Some(place)).await);
    let job = a.engine.send_far(vec![source(&dir.path().join("a.bin"))], None);
    until(|| a.state(job).phase == Phase::Code).await;
    let code = Code::find(&a.state(job).code.unwrap()).unwrap();
    for n in 1..=2 {
        let get = b.engine.receive_far(code.clone());
        until(|| b.state(get).phase == Phase::Decide).await;
        assert_eq!((b.state(get).count, b.state(get).total), (1, 20_000_000));
        assert_eq!(to.exists(), n > 1, "nothing may be written before the answer");
        b.engine.job(get).unwrap().answer(Some(folder(&to)));
        let state = b.over(get).await;
        assert_eq!(state.phase, Phase::Done, "{:?}", state.error);
        assert_eq!(state.peer.unwrap().id, "");
        until(|| a.state(job).deliveries == n).await;
    }
    assert!(fs::read(to.join("a.bin")).unwrap() == data);
    assert_eq!(fs::read_dir(&to).unwrap().count(), 1);
    // Two receivers at once: the second waits for its turn. One of them says no.
    let first = b.engine.receive_far(code.clone());
    until(|| b.state(first).phase == Phase::Decide).await;
    let second = b.engine.receive_far(code.clone());
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert_eq!(b.state(second).phase, Phase::Connecting);
    b.engine.job(first).unwrap().answer(None);
    assert_eq!(b.over(first).await.phase, Phase::Declined);
    until(|| b.state(second).phase == Phase::Decide).await;
    b.engine.job(second).unwrap().answer(Some(folder(&to)));
    assert_eq!(b.over(second).await.phase, Phase::Done);

    a.engine.job(job).unwrap().cancel();
    assert_eq!(a.over(job).await.phase, Phase::Cancelled);
}

fn http(address: &str, request: &str) -> String {
    let mut stream = TcpStream::connect(address).unwrap();
    stream.write_all(request.as_bytes()).unwrap();
    let mut answer = vec![];
    stream.read_to_end(&mut answer).unwrap();
    String::from_utf8_lossy(&answer).into_owned()
}

#[tokio::test(flavor = "multi_thread")]
async fn the_page_for_devices_without_the_app() {
    let dir = tempfile::tempdir().unwrap();
    fs::write(dir.path().join("a <b>.txt"), "0123456789").ok();
    fs::write(dir.path().join("a&b.txt"), "0123456789").unwrap();
    let to = dir.path().join("to");
    let a = side("K2", None).await;
    let links = a.engine.start_web(vec![source(&dir.path().join("a&b.txt"))], 0).await.unwrap();
    let (address, word) = links[0].strip_prefix("http://").unwrap().split_once('/').unwrap();
    let get = |path: String, extra: &str| {
        http(address, &format!("GET {path} HTTP/1.1\r\nHost: x\r\nConnection: close\r\n{extra}\r\n"))
    };
    let page = get(format!("/{word}"), "");
    assert!(page.contains("a&amp;b.txt") && page.contains("K2") && page.contains("10 B"));
    assert!(get("/wrongword".into(), "").starts_with("HTTP/1.1 404"));
    assert!(get("/wrongword/0".into(), "").starts_with("HTTP/1.1 404"));
    assert!(get(format!("/{word}/0"), "").ends_with("0123456789"));
    let part = get(format!("/{word}/0"), "Range: bytes=4-6\r\n");
    assert!(part.starts_with("HTTP/1.1 206") && part.ends_with("\r\n\r\n456"), "{part}");
    let post = |path: &str, body: &str| {
        let length = body.len();
        format!("POST /{path} HTTP/1.1\r\nHost: x\r\nConnection: close\r\nContent-Length: {length}\r\n\r\n{body}")
    };
    let offer = r#"[{"name":"../../x.txt","size":5},{"name":"y.txt","size":5}]"#;
    let asked = |word: &str| {
        let (address, request) = (address.to_string(), post(&format!("{word}/ask"), offer));
        std::thread::spawn(move || http(&address, &request))
    };
    assert!(asked("wrongword").join().unwrap().starts_with("HTTP/1.1 404"));

    // No.
    let answer = asked(word);
    let first = a.asked().await;
    a.engine.job(first).unwrap().answer(None);
    assert!(answer.join().unwrap().starts_with("HTTP/1.1 403"));

    // The browser is closed while the user thinks.
    let mut gone = TcpStream::connect(address).unwrap();
    gone.write_all(post(&format!("{word}/ask"), offer).as_bytes()).unwrap();
    until(|| a.incoming() != Some(first)).await;
    let second = a.asked().await;
    drop(gone);
    assert_eq!(a.over(second).await.phase, Phase::Cancelled);

    // Yes, and then only what was offered.
    let answer = asked(word);
    until(|| a.incoming() != Some(second)).await;
    let third = a.asked().await;
    assert_eq!((a.state(third).count, a.state(third).total), (2, 10));
    assert!(!to.exists(), "nothing may be written before the answer");
    a.engine.job(third).unwrap().answer(Some(folder(&to)));
    let answer = answer.join().unwrap();
    let token = answer.rsplit("\r\n").next().unwrap();
    let send = |token: &str, index: u32, body: &str| {
        http(address, &post(&format!("{word}/send?token={token}&index={index}"), body))
    };
    assert!(send("WRONG", 0, "hello").starts_with("HTTP/1.1 404"));
    assert!(send(token, 0, "hello, more").starts_with("HTTP/1.1 400"));
    assert!(send(token, 2, "hello").starts_with("HTTP/1.1 404"));
    assert!(send(token, 0, "hello").starts_with("HTTP/1.1 200"));
    assert!(send(token, 0, "again").starts_with("HTTP/1.1 409"));
    assert!(send(token, 1, "world").starts_with("HTTP/1.1 200"));
    let state = a.over(third).await;
    assert_eq!((state.phase, state.saved.len()), (Phase::Done, 2));
    assert!(!dir.path().join("x.txt").exists());
    assert_eq!(fs::read_dir(&to).unwrap().count(), 2);
    assert_eq!(fs::read(&state.saved[0]).unwrap(), b"hello");
    assert_eq!(fs::read(&state.saved[1]).unwrap(), b"world");
}

/// A device that does not keep to the rules, or only looks as if it did.
struct Stranger {
    stream: tokio_rustls::TlsStream<tokio::net::TcpStream>,
}

impl Stranger {
    async fn offer(to: &Side, offer: Value) -> Self {
        let stream = husnexa_engine::connect_as_stranger(to.engine.port, &to.engine.id()).await.unwrap();
        let mut stranger = Self { stream };
        stranger.say(offer).await;
        stranger
    }
    async fn frame(&mut self, kind: u8, content: &[u8]) {
        use tokio::io::AsyncWriteExt;
        let mut frame = vec![kind];
        frame.extend((content.len() as u32).to_be_bytes());
        frame.extend(content);
        let _ = self.stream.write_all(&frame).await;
        let _ = self.stream.flush().await;
    }
    async fn say(&mut self, message: Value) {
        self.frame(1, message.to_string().as_bytes()).await;
    }
    async fn hear(&mut self) -> Option<Value> {
        use tokio::io::AsyncReadExt;
        let mut head = [0; 5];
        self.stream.read_exact(&mut head).await.ok()?;
        let mut content = vec![0; u32::from_be_bytes(head[1..].try_into().unwrap()) as usize];
        self.stream.read_exact(&mut content).await.ok()?;
        serde_json::from_slice(&content).ok()
    }
}

fn offered(name: &str, size: u64, transfer: &str) -> Value {
    serde_json::json!({ "say": "offer", "from": { "name": name }, "files": [{ "name": "a.bin", "size": size }], "transfer": transfer })
}

#[tokio::test(flavor = "multi_thread")]
async fn a_sender_gets_only_what_was_agreed() {
    let dir = tempfile::tempdir().unwrap();
    let to = dir.path().join("to");
    let b = side("B", None).await;

    let mut stranger = Stranger::offer(&b, offered(&"X".repeat(100_000), 5, "1")).await;
    let ask = b.asked().await;
    assert_eq!(b.state(ask).peer.unwrap().name.len(), 60);
    b.engine.job(ask).unwrap().answer(Some(folder(&to)));
    assert_eq!(stranger.hear().await.unwrap()["say"], "accept");
    for _ in 0..3 {
        stranger.say(serde_json::json!({ "say": "file", "file": 0, "start": 0 })).await;
        stranger.frame(2, b"hello").await;
    }
    assert_eq!(b.over(ask).await.phase, Phase::Failed);
    assert_eq!(fs::read_dir(&to).unwrap().filter(|e| e.as_ref().unwrap().file_name() != ".husnexa").count(), 1);

    // Sizes that nobody can count, and an offer of nothing.
    for bad in [offered("X", u64::MAX, "2"), serde_json::json!({ "say": "offer", "from": { "name": "X" }, "files": [] })] {
        assert!(Stranger::offer(&b, bad).await.hear().await.is_none());
    }
    // Only a few questions at once, and none at all when hidden.
    let mut open = vec![];
    for n in 0..3 {
        let before = b.incoming();
        open.push(Stranger::offer(&b, offered("X", 5, &format!("q{n}"))).await);
        until(|| b.incoming() != before).await;
    }
    assert_eq!(Stranger::offer(&b, offered("X", 5, "q4")).await.hear().await.unwrap()["say"], "decline");
    let last = b.asked().await;
    drop(open);
    b.over(last).await;
    b.engine.visible.store(false, Ordering::Relaxed);
    assert_eq!(Stranger::offer(&b, offered("X", 5, "q5")).await.hear().await.unwrap()["say"], "decline");
    assert_eq!(b.incoming(), Some(last));
}

#[tokio::test(flavor = "multi_thread")]
async fn the_same_file_twice_at_once() {
    let dir = tempfile::tempdir().unwrap();
    let data = noise(80_000_000);
    fs::write(dir.path().join("film.mp4"), &data).unwrap();
    let to = dir.path().join("to");
    let (a, b) = (side("A", None).await, side("B", None).await);
    meet(&a, &b).await;
    let mut jobs = vec![];
    for _ in 0..2 {
        let before = b.incoming();
        let job = a.engine.send(b.engine.id(), vec![source(&dir.path().join("film.mp4"))], None);
        until(|| b.incoming() != before).await;
        jobs.push((job, b.incoming().unwrap()));
    }
    for (_, ask) in &jobs {
        b.engine.job(*ask).unwrap().answer(Some(folder(&to)));
    }
    for (job, ask) in jobs {
        assert_eq!(a.over(job).await.phase, Phase::Done);
        let state = b.over(ask).await;
        assert_eq!(state.phase, Phase::Done, "{:?}", state.error);
        assert!(fs::read(&state.saved[0]).unwrap() == data);
    }
    assert!(!to.join(".husnexa").exists());
}
