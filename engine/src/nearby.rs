//! Finds the devices on the same network.
//!
//! Every few seconds a device asks "who is here?". The question goes to a multicast group and, because many routers
//! swallow multicast, also straight to every device that is already known. When the user looks for devices, every
//! address of the home network is asked once.

use std::collections::{BTreeMap, HashSet};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, SocketAddrV4};
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use tokio::net::UdpSocket;

use crate::wire::Device;
use crate::Engine;

const GROUP: Ipv4Addr = Ipv4Addr::new(239, 77, 86, 17);
const EVERY: Duration = Duration::from_secs(4);
const GONE_AFTER: Duration = Duration::from_secs(18);

#[derive(Serialize, Deserialize, PartialEq, Eq, Clone, Copy)]
#[serde(rename_all = "snake_case")]
enum Say {
    /// I am here, who else?
    Ask,
    Here,
    Bye,
}

#[derive(Serialize, Deserialize)]
struct Call {
    husnexa: u32,
    say: Say,
    /// Where files are accepted.
    port: u16,
    from: Device,
}

struct Seen {
    device: Device,
    addresses: Vec<(SocketAddr, Instant)>,
}

#[derive(Serialize, PartialEq, Clone)]
pub struct Near {
    #[serde(flatten)]
    pub device: Device,
    pub address: String,
}

#[derive(Default)]
pub struct Nearby {
    seen: Mutex<BTreeMap<String, Seen>>,
    /// Addresses the user typed, asked every time.
    typed: Mutex<HashSet<SocketAddr>>,
    told: Mutex<Option<Vec<Near>>>,
}

impl Nearby {
    /// Where to reach a device, the freshest address first.
    pub fn addresses(&self, id: &str) -> Vec<SocketAddr> {
        let seen = self.seen.lock().unwrap();
        let mut list = seen.get(id).map_or(vec![], |s| s.addresses.clone());
        list.sort_by_key(|(_, time)| std::cmp::Reverse(*time));
        list.into_iter().map(|(addr, _)| addr).collect()
    }

    pub fn device(&self, id: &str) -> Option<Device> {
        self.seen.lock().unwrap().get(id).map(|s| s.device.clone())
    }

    fn list(&self) -> Vec<Near> {
        let seen = self.seen.lock().unwrap();
        seen.values()
            .filter_map(|s| {
                let (addr, _) = s.addresses.iter().max_by_key(|(_, time)| *time)?;
                Some(Near { device: s.device.clone(), address: addr.ip().to_string() })
            })
            .collect()
    }

    fn known(&self) -> HashSet<SocketAddr> {
        let mut all = self.typed.lock().unwrap().clone();
        for seen in self.seen.lock().unwrap().values() {
            all.extend(seen.addresses.iter().map(|(a, _)| *a));
        }
        all
    }

    fn heard(&self, device: Device, addr: SocketAddr) {
        let mut seen = self.seen.lock().unwrap();
        // Nobody has hundreds of devices; a flood of invented ones must not fill the memory.
        if seen.len() >= 200 && !seen.contains_key(&device.id) {
            return;
        }
        let entry = seen
            .entry(device.id.clone())
            .or_insert_with(|| Seen { device: device.clone(), addresses: vec![] });
        entry.device = device;
        entry.addresses.retain(|(a, _)| *a != addr);
        entry.addresses.push((addr, Instant::now()));
        if entry.addresses.len() > 8 {
            entry.addresses.remove(0);
        }
    }

    fn forget_old(&self) {
        self.seen.lock().unwrap().retain(|_, s| {
            s.addresses.retain(|(_, time)| time.elapsed() < GONE_AFTER);
            !s.addresses.is_empty()
        });
    }
}

/// Our addresses on real networks.
pub fn own_addresses() -> Vec<Ipv4Addr> {
    let mut list: Vec<_> = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter(|i| !i.is_loopback())
        .filter_map(|i| match i.ip() {
            IpAddr::V4(ip) if !ip.is_link_local() => Some(ip),
            _ => None,
        })
        .collect();
    // Home networks first: they are the ones a guest can reach.
    list.sort_by_key(|ip| match ip.octets() {
        [192, 168, ..] => 0,
        [10, ..] => 1,
        _ => 2,
    });
    list.dedup();
    list
}

impl Engine {
    fn call(&self, say: Say) -> Vec<u8> {
        serde_json::to_vec(&Call {
            husnexa: 1,
            say,
            port: self.port,
            from: self.me(),
        })
        .unwrap()
    }

    pub(crate) fn tell_devices(&self) {
        let list = self.nearby.list();
        let mut told = self.nearby.told.lock().unwrap();
        if told.as_ref() != Some(&list) {
            (self.events)(serde_json::json!({ "event": "devices", "devices": &list }).to_string());
            *told = Some(list);
        }
    }

    /// Forgets what was told before, so that a restarted window hears everything again.
    pub fn tell_again(&self) {
        *self.nearby.told.lock().unwrap() = None;
        self.tell_devices();
    }

    pub fn add_address(&self, addr: SocketAddr) {
        self.nearby.typed.lock().unwrap().insert(addr);
        self.look.notify_one();
    }

    /// Asks every address of the network now.
    pub fn look_everywhere(&self) {
        self.everywhere.store(true, Ordering::Relaxed);
        self.look.notify_one();
    }

    pub(crate) async fn listen_nearby(self: Arc<Self>, socket: Arc<UdpSocket>) {
        let mut buffer = vec![0; 4096];
        loop {
            // Windows reports earlier questions that nobody answered as errors here.
            let Ok((n, source)) = socket.recv_from(&mut buffer).await else {
                tokio::time::sleep(Duration::from_millis(5)).await;
                continue;
            };
            let Ok(mut call) = serde_json::from_slice::<Call>(&buffer[..n]) else { continue };
            if call.husnexa != 1 || call.from.id == self.id() || call.from.id.len() != 64 {
                continue;
            }
            call.from.shorten();
            if call.say == Say::Bye {
                let mut seen = self.nearby.seen.lock().unwrap();
                // Only the device itself can say goodbye, not somebody else in its name.
                if seen.get(&call.from.id).is_some_and(|s| {
                    s.addresses.iter().any(|(a, _)| a.ip() == source.ip())
                }) {
                    seen.remove(&call.from.id);
                }
                drop(seen);
                self.tell_devices();
                continue;
            }
            self.nearby.heard(call.from, SocketAddr::new(source.ip(), call.port));
            self.tell_devices();
            if call.say == Say::Ask && self.visible.load(Ordering::Relaxed) {
                let _ = socket.send_to(&self.call(Say::Here), source).await;
            }
        }
    }

    pub(crate) async fn ask_nearby(self: Arc<Self>, socket: Arc<UdpSocket>) {
        let mut joined = HashSet::new();
        let mut scanned = HashSet::new();
        loop {
            let own = own_addresses();
            for ip in &own {
                if joined.insert(*ip) {
                    let _ = socket.join_multicast_v4(GROUP, *ip);
                }
            }
            joined.retain(|ip| own.contains(ip));
            scanned.retain(|ip| own.contains(ip));

            // A hidden device keeps quiet. It still hears the others.
            if self.visible.load(Ordering::Relaxed) {
                let ask = self.call(Say::Ask);
                for ip in &own {
                    let _ = socket2::SockRef::from(&*socket).set_multicast_if_v4(ip);
                    let _ = socket.send_to(&ask, SocketAddrV4::new(GROUP, self.common_port)).await;
                }
                for addr in self.nearby.known() {
                    let _ = socket.send_to(&ask, addr).await;
                }
                let everywhere = self.everywhere.swap(false, Ordering::Relaxed);
                for ip in &own {
                    if !scanned.insert(*ip) && !everywhere {
                        continue;
                    }
                    let [a, b, c, d] = ip.octets();
                    for last in (1..255).filter(|last| *last != d) {
                        let _ = socket.send_to(&ask, (Ipv4Addr::new(a, b, c, last), self.common_port)).await;
                        if last % 32 == 0 {
                            tokio::time::sleep(Duration::from_millis(3)).await;
                        }
                    }
                }
            }
            self.nearby.forget_old();
            self.tell_devices();
            tokio::select! {
                _ = tokio::time::sleep(EVERY) => {}
                _ = self.look.notified() => {}
            }
        }
    }

    pub(crate) async fn say_bye(&self, socket: &UdpSocket) {
        let bye = self.call(Say::Bye);
        for addr in self.nearby.known() {
            let _ = socket.send_to(&bye, addr).await;
        }
    }
}
