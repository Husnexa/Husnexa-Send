//! Measures real transfers between two engines on this computer:  speed <folder for the test files> [far]

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use husnexa_engine::{Code, Device, Engine, Folders, Phase, Source};
use iroh::SecretKey;

#[tokio::main]
async fn main() {
    let dir = std::path::PathBuf::from(std::env::args().nth(1).unwrap());
    let far = std::env::args().nth(2).as_deref() == Some("far");
    let mut sides = vec![];
    for name in ["A", "B"] {
        let asked = Arc::new(Mutex::new(None));
        let sink = asked.clone();
        let me = Device { name: name.into(), ..Default::default() };
        let engine = Engine::start(SecretKey::generate(), me, 0, true, None, Arc::new(move |text| {
            let event: serde_json::Value = serde_json::from_str(&text).unwrap();
            if event["phase"] == "decide" {
                *sink.lock().unwrap() = event["id"].as_u64();
            }
        }))
        .await
        .unwrap();
        sides.push((engine, asked));
    }
    let (a, b) = (&sides[0].0, &sides[1].0);
    a.add_address(format!("127.0.0.1:{}", b.port).parse().unwrap());
    tokio::time::sleep(Duration::from_millis(500)).await;
    for mb in [64u64, if far { 64 } else { 1000 }] {
        let file = dir.join(format!("speed-{mb}.bin"));
        let mut content = vec![0u8; (mb * 1_000_000) as usize];
        content.iter_mut().enumerate().for_each(|(i, b)| *b = (i.wrapping_mul(2654435761) >> 13) as u8);
        std::fs::write(&file, content).unwrap();
        let to = dir.join("got");
        let _ = std::fs::remove_dir_all(&to);
        let folders = Folders { main: to.clone(), kinds: Default::default() };
        let source: Source = serde_json::from_value(serde_json::json!({ "path": file })).unwrap();
        let start = Instant::now();
        let get = if far {
            let send = a.send_far(vec![source], None);
            while a.job(send).unwrap().phase() != Phase::Code {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
            println!("code after {:.2} s", start.elapsed().as_secs_f64());
            let get = b.receive_far(Code::find(&a.job(send).unwrap().state().code.unwrap()).unwrap());
            while b.job(get).unwrap().phase() != Phase::Decide {
                tokio::time::sleep(Duration::from_millis(1)).await;
            }
            b.job(get).unwrap().answer(Some(folders));
            get
        } else {
            *sides[1].1.lock().unwrap() = None;
            a.send(b.id(), vec![source], None);
            let get = loop {
                if let Some(id) = *sides[1].1.lock().unwrap() {
                    break id;
                }
                tokio::time::sleep(Duration::from_millis(1)).await;
            };
            println!("asked after {:.3} s", start.elapsed().as_secs_f64());
            b.job(get).unwrap().answer(Some(folders));
            get
        };
        let start = Instant::now();
        let mut phase = Phase::Connecting;
        let job = b.job(get).unwrap();
        while !phase.is_over() {
            if job.phase() != phase {
                phase = job.phase();
                println!("  {:.2} s {phase:?} direct {:?}", start.elapsed().as_secs_f64(), job.state().direct);
            }
            tokio::time::sleep(Duration::from_millis(2)).await;
        }
        let time = start.elapsed().as_secs_f64();
        let mbit = mb as f64 * 8.0 / time;
        println!("{mb} MB in {time:.2} s = {mbit:.0} Mbit/s {:?}", job.state().error);
        let _ = std::fs::remove_dir_all(&to);
        std::fs::remove_file(file).unwrap();
    }
}
