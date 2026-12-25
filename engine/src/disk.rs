//! Reading the files to send and saving what arrives.

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io;
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};

/// Unfinished files wait here, so that a broken transfer continues where it stopped.
const PARTS: &str = ".husnexa";
pub const KEEP_PARTS: Duration = Duration::from_secs(3 * 24 * 60 * 60);
/// Unfinished files that are being written right now.
static BUSY: LazyLock<Mutex<HashSet<PathBuf>>> = LazyLock::new(Default::default);
pub const MAX_FILES: usize = 20_000;

/// What the user picked: a file, a whole folder, or (Android) an open file descriptor.
#[derive(Clone, Debug, Deserialize)]
pub struct Source {
    #[serde(default)]
    pub path: PathBuf,
    #[serde(default)]
    pub fd: Option<i32>,
    /// The name for the other device. Slashes make folders. Taken from the path when missing.
    #[serde(default)]
    pub name: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct FileInfo {
    pub name: String,
    pub size: u64,
    /// Seconds since 1970, or 0.
    #[serde(default)]
    pub modified: u64,
}

#[derive(Clone, Debug)]
pub struct Item {
    pub info: FileInfo,
    source: Source,
}

fn seconds(time: io::Result<SystemTime>) -> u64 {
    time.ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_secs())
}

impl Item {
    pub fn open(&self) -> io::Result<File> {
        open(&self.source)
    }

    /// Whether the file still looks as it did when it was offered.
    pub fn is_unchanged(&self) -> bool {
        self.open().and_then(|f| f.metadata()).is_ok_and(|m| {
            m.len() == self.info.size && seconds(m.modified()) == self.info.modified
        })
    }
}

fn open(source: &Source) -> io::Result<File> {
    #[cfg(unix)]
    if let Some(fd) = source.fd {
        use std::os::fd::BorrowedFd;
        // The app keeps the descriptor open as long as the files are offered.
        return Ok(File::from(
            unsafe { BorrowedFd::borrow_raw(fd) }.try_clone_to_owned()?,
        ));
    }
    File::open(&source.path)
}

/// Reads at a position without moving a shared cursor: two devices may read the same file at once.
pub fn read_at(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<usize> {
    #[cfg(unix)]
    return std::os::unix::fs::FileExt::read_at(file, buffer, offset);
    #[cfg(windows)]
    return std::os::windows::fs::FileExt::seek_read(file, buffer, offset);
}

/// Lists every file, also those inside folders.
pub fn collect(sources: &[Source]) -> Result<Vec<Item>> {
    let mut items = Vec::new();
    for source in sources {
        let name = match &source.name {
            Some(name) => name.replace('\\', "/"),
            None => source
                .path
                .file_name()
                .context("a file has no name")?
                .to_string_lossy()
                .into_owned(),
        };
        if source.fd.is_none() && source.path.is_dir() {
            walk(&source.path, &name, &mut items)?;
        } else {
            add(source.clone(), name, &mut items)?;
        }
    }
    if items.is_empty() {
        bail!("nothing_to_send");
    }
    Ok(items)
}

fn add(source: Source, name: String, items: &mut Vec<Item>) -> Result<()> {
    if items.len() >= MAX_FILES {
        bail!("too_many_files");
    }
    let meta = open(&source)
        .and_then(|f| f.metadata())
        .with_context(|| format!("cannot_read: {name}"))?;
    items.push(Item {
        info: FileInfo {
            name,
            size: meta.len(),
            modified: seconds(meta.modified()),
        },
        source,
    });
    Ok(())
}

fn walk(folder: &Path, prefix: &str, items: &mut Vec<Item>) -> Result<()> {
    let mut entries: Vec<_> = fs::read_dir(folder)
        .with_context(|| format!("cannot_read: {prefix}"))?
        .collect::<io::Result<_>>()?;
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let kind = entry.file_type()?;
        let name = format!("{prefix}/{}", entry.file_name().to_string_lossy());
        if kind.is_dir() {
            if entry.file_name() != PARTS {
                walk(&entry.path(), &name, items)?;
            }
        } else if kind.is_file() {
            let source = Source {
                path: entry.path(),
                fd: None,
                name: None,
            };
            add(source, name, items)?;
        }
        // Links are left out: they could point anywhere, even back to this folder.
    }
    Ok(())
}

/// Where received files go.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct Folders {
    pub main: PathBuf,
    /// Other folders by kind: photo, video, music, document, app. Missing kinds go to `main`.
    #[serde(default)]
    pub kinds: HashMap<String, PathBuf>,
}

pub fn kind_of(name: &str) -> &'static str {
    let end = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    match end.as_str() {
        "jpg" | "jpeg" | "png" | "gif" | "webp" | "heic" | "heif" | "bmp" | "avif" | "dng" => {
            "photo"
        }
        "mp4" | "mkv" | "mov" | "avi" | "webm" | "3gp" | "m4v" | "ts" | "wmv" => "video",
        "mp3" | "m4a" | "wav" | "flac" | "ogg" | "opus" | "aac" | "amr" => "music",
        "pdf" | "doc" | "docx" | "xls" | "xlsx" | "ppt" | "pptx" | "txt" | "csv" | "odt"
        | "epub" => "document",
        "apk" | "apks" | "exe" | "msi" => "app",
        _ => "other",
    }
}

/// The name comes from another device: nothing in it may lead out of the folder.
fn safe_parts(name: &str) -> Vec<String> {
    let mut parts: Vec<String> = name
        .split(['/', '\\'])
        .filter_map(|part| {
            let part: String = part
                .chars()
                .filter(|c| !c.is_control())
                // Characters that turn the reading direction round can hide the real ending of a file.
                .filter(|c| !matches!(c, '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}'))
                .map(|c| if "<>:\"|?*".contains(c) { '_' } else { c })
                .collect();
            // Windows drops dots and spaces at the end, and a long gap would push the real ending out of sight.
            let part = part.trim_start().trim_end_matches(|c: char| c == '.' || c.is_whitespace());
            let part = &close_gaps(part);
            if part.is_empty() {
                return None;
            }
            let stem = part.split('.').next().unwrap_or("").trim_end().to_uppercase();
            let numbered = |s: &str| {
                let mut letters = s.chars();
                matches!(letters.next(), Some('0'..='9' | '¹' | '²' | '³')) && letters.next().is_none()
            };
            let reserved = matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$")
                || ["COM", "LPT"].iter().any(|d| stem.strip_prefix(d).is_some_and(numbered));
            let part = if reserved || part.eq_ignore_ascii_case(PARTS) {
                format!("_{part}")
            } else {
                part.to_string()
            };
            Some(shorten(&part))
        })
        .collect();
    if parts.is_empty() {
        parts.push("file".into());
    }
    parts
}

/// Leaves at most three spaces in a row.
fn close_gaps(name: &str) -> String {
    let mut spaces = 0;
    name.chars()
        .filter(|c| {
            spaces = if c.is_whitespace() { spaces + 1 } else { 0 };
            spaces <= 3
        })
        .collect()
}

/// The name as it will be saved: what the user sees is what the user gets.
pub fn clean_name(name: &str) -> String {
    safe_parts(name).join("/")
}

/// File systems allow 255 bytes for one name.
fn shorten(name: &str) -> String {
    if name.len() <= 200 {
        return name.to_string();
    }
    let ending = match name.rfind('.') {
        Some(i) if name.len() - i <= 12 => &name[i..],
        _ => "",
    };
    let mut end = 200 - ending.len();
    while !name.is_char_boundary(end) {
        end -= 1;
    }
    format!("{}{ending}", &name[..end])
}

/// `photo.jpg` becomes `photo (1).jpg` when there already is one.
fn numbered(name: &str, n: u32) -> String {
    match name.rfind('.') {
        _ if n == 0 => name.to_string(),
        Some(dot) if dot > 0 => format!("{} ({n}){}", &name[..dot], &name[dot..]),
        _ => format!("{name} ({n})"),
    }
}

/// Saves the files of one transfer.
#[derive(Clone)]
pub struct Saver {
    folders: Folders,
}

impl Saver {
    pub fn new(folders: Folders) -> Self {
        Self { folders }
    }

    /// `owner` keeps the unfinished files of different devices apart.
    pub fn part_path(&self, owner: &str, info: &FileInfo) -> PathBuf {
        let mut hash = blake3::Hasher::new();
        for text in [owner, &info.name] {
            hash.update(&(text.len() as u64).to_le_bytes());
            hash.update(text.as_bytes());
        }
        hash.update(&info.size.to_le_bytes());
        hash.update(&info.modified.to_le_bytes());
        let name = hash.finalize().to_hex();
        self.folders.main.join(PARTS).join(&name.as_str()[..32])
    }

    /// The unfinished file, for this transfer alone. Another one that brings the same file at the same time gets
    /// a place of its own.
    pub fn claim(&self, owner: &str, info: &FileInfo) -> Claim {
        let mut busy = BUSY.lock().unwrap();
        let mut path = self.part_path(owner, info);
        let first = path.clone();
        for n in 1.. {
            if busy.insert(path.clone()) {
                break;
            }
            path = again(&first, n);
        }
        Claim(path)
    }

    /// Throws away what has arrived of a file. The user does not want it any more.
    pub fn discard(&self, owner: &str, info: &FileInfo) {
        let first = self.part_path(owner, info);
        for path in [first.clone(), again(&first, 1), again(&first, 2)] {
            if !BUSY.lock().unwrap().contains(&path) {
                let _ = fs::remove_file(path);
            }
        }
    }

    pub fn prepare(&self) -> Result<()> {
        clear_parts(&self.folders.main, KEEP_PARTS);
        fs::create_dir_all(self.folders.main.join(PARTS))
            .with_context(|| format!("cannot_save: {}", self.folders.main.to_string_lossy()))
    }

    /// Whether everything fits. `left` holds each file with the bytes that are still to come.
    pub fn has_room(&self, left: &[(&FileInfo, u64)]) -> bool {
        let Ok(free) = fs4::available_space(&self.folders.main) else { return true };
        let mut sums: HashMap<u64, u64> = HashMap::new();
        for (info, bytes) in left {
            let (folder, _) = self.target(info);
            // Folders with the same free space are on the same drive. The folder may not exist yet.
            let place = folder.ancestors().find(|f| f.exists());
            let room = place.and_then(|f| fs4::available_space(f).ok()).unwrap_or(free);
            let sum = sums.entry(room).or_default();
            *sum = sum.saturating_add(*bytes);
        }
        // Each file first grows in the main folder.
        left.iter().all(|(_, bytes)| *bytes <= free) && sums.iter().all(|(room, sum)| sum <= room)
    }

    /// The folder for a file, and its name. A folder stays together, single files may be sorted by kind.
    fn target(&self, info: &FileInfo) -> (PathBuf, String) {
        let mut parts = safe_parts(&info.name);
        let name = parts.pop().unwrap();
        if parts.is_empty() {
            let folder = self.folders.kinds.get(kind_of(&name));
            return (folder.unwrap_or(&self.folders.main).clone(), name);
        }
        let mut folder = self.folders.main.clone();
        folder.extend(parts);
        (folder, name)
    }

    /// The same file from an earlier transfer: it need not travel again.
    pub fn existing(&self, info: &FileInfo) -> Option<PathBuf> {
        let (folder, name) = self.target(info);
        let path = folder.join(name);
        let meta = fs::metadata(&path).ok()?;
        let same = meta.is_file()
            && info.modified > 0
            && meta.len() == info.size
            && seconds(meta.modified()) == info.modified;
        same.then_some(path)
    }

    /// Moves a finished part to its folder under a free name.
    pub fn finish(&self, part: &Path, info: &FileInfo) -> Result<PathBuf> {
        #[cfg(windows)]
        mark_foreign(part, &info.name);
        if info.modified > 0 {
            if let Ok(file) = File::options().write(true).open(part) {
                let _ = file.set_modified(UNIX_EPOCH + Duration::from_secs(info.modified));
            }
        }
        let (folder, name) = self.target(info);
        match place(part, &folder, &name) {
            // The folder for this kind may be gone, for example on a removed drive.
            Err(_) if part.exists() && !folder.starts_with(&self.folders.main) => {
                place(part, &self.folders.main, &name)
            }
            other => other,
        }
    }

    /// Removes the folder for unfinished files when it is empty.
    pub fn tidy(&self) {
        remove_if_unused(&self.folders.main.join(PARTS));
    }
}

/// Frees the name of an unfinished file when the work on it ends.
pub struct Claim(PathBuf);

impl Claim {
    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for Claim {
    fn drop(&mut self) {
        BUSY.lock().unwrap().remove(&self.0);
    }
}

fn again(part: &Path, n: u32) -> PathBuf {
    let mut name = part.as_os_str().to_owned();
    name.push(format!("-{n}"));
    name.into()
}

/// Removes unfinished files that nobody has continued for this long.
pub fn clear_parts(main: &Path, older_than: Duration) {
    let parts = main.join(PARTS);
    let Ok(entries) = fs::read_dir(&parts) else { return };
    for entry in entries.flatten() {
        let age = entry.metadata().and_then(|m| m.modified()).ok().and_then(|t| t.elapsed().ok());
        let old = age.is_some_and(|age| age >= older_than);
        if old && !BUSY.lock().unwrap().contains(&entry.path()) {
            let _ = fs::remove_file(entry.path());
        }
    }
    remove_if_unused(&parts);
}

/// Another transfer may be about to put its first file there.
fn remove_if_unused(parts: &Path) {
    let busy = BUSY.lock().unwrap();
    if !busy.iter().any(|path| path.starts_with(parts)) {
        let _ = fs::remove_dir(parts);
    }
}

/// Tells Windows that the file comes from another computer, as browsers do. It then warns before it starts a program.
#[cfg(windows)]
fn mark_foreign(part: &Path, name: &str) {
    if matches!(kind_of(name), "photo" | "video" | "music") {
        return;
    }
    let mut stream = part.as_os_str().to_owned();
    stream.push(":Zone.Identifier");
    let _ = fs::write(stream, "[ZoneTransfer]\r\nZoneId=3\r\n");
}

fn place(part: &Path, folder: &Path, name: &str) -> Result<PathBuf> {
    fs::create_dir_all(folder)
        .with_context(|| format!("cannot_save: {}", folder.to_string_lossy()))?;
    for n in 0.. {
        let target = folder.join(numbered(name, n));
        // Reserving the name first: two transfers may finish the same name at once.
        match File::options().write(true).create_new(true).open(&target) {
            Ok(_) => {}
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(e)
                    .with_context(|| format!("cannot_save: {}", target.to_string_lossy()))
            }
        }
        if fs::rename(part, &target).is_err() {
            // Another drive. Half a file must never have the final name, not even after a crash.
            let copy = target.with_file_name(format!(".husnexa-{}", crate::code::random_letters(12)));
            if let Err(e) = fs::copy(part, &copy).and_then(|_| fs::rename(&copy, &target)) {
                let _ = fs::remove_file(&copy);
                let _ = fs::remove_file(&target);
                return Err(e)
                    .with_context(|| format!("cannot_save: {}", target.to_string_lossy()));
            }
            let _ = fs::remove_file(part);
        }
        return Ok(target);
    }
    unreachable!()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_stay_inside_the_folder() {
        assert_eq!(safe_parts("../../a.txt"), ["a.txt"]);
        assert_eq!(safe_parts("C:\\Windows\\x.dll"), ["C_", "Windows", "x.dll"]);
        assert_eq!(safe_parts("/etc/passwd"), ["etc", "passwd"]);
        assert_eq!(safe_parts("nul.txt"), ["_nul.txt"]);
        assert_eq!(safe_parts(".. / ..."), ["file"]);
        assert_eq!(safe_parts(".husnexa/x"), ["_.husnexa", "x"]);
        assert_eq!(safe_parts(".husnexa. ./x"), ["_.husnexa", "x"]);
        assert_eq!(safe_parts("x.exe. ."), ["x.exe"]);
        for name in ["CON .txt", "COM¹.txt", "conin$", "lpt9"] {
            assert_eq!(safe_parts(name), [format!("_{name}")]);
        }
        assert_eq!(safe_parts("COM10.txt"), ["COM10.txt"]);
        let hidden = format!("photo.jpg{}.exe", " ".repeat(150));
        assert_eq!(safe_parts(&hidden), ["photo.jpg   .exe"]);
        assert_eq!(safe_parts("photo\u{202E}gpj.exe"), ["photogpj.exe"]);
        assert_eq!(safe_parts("تصویر 1.jpg"), ["تصویر 1.jpg"]);
        assert!(safe_parts(&"ا".repeat(400))[0].len() <= 200);
    }

    #[test]
    fn nothing_is_overwritten() {
        let dir = tempfile::tempdir().unwrap();
        let main = dir.path().to_path_buf();
        let photos = main.join("Photos");
        let saver = Saver::new(Folders {
            main: main.clone(),
            kinds: HashMap::from([("photo".into(), photos.clone())]),
        });
        saver.prepare().unwrap();
        let save = |name: &str| {
            let info = FileInfo { name: name.into(), size: 1, modified: 5 };
            let part = saver.part_path("x", &info);
            fs::write(&part, name).unwrap();
            let path = saver.finish(&part, &info).unwrap();
            assert!(!part.exists());
            assert_eq!(fs::read_to_string(&path).unwrap(), name);
            path
        };
        assert_eq!(save("a.txt"), main.join("a.txt"));
        assert_eq!(save("a.txt"), main.join("a (1).txt"));
        assert_eq!(save("b.JPG"), photos.join("b.JPG"));
        assert_eq!(save("trip/b.jpg"), main.join("trip").join("b.jpg"));
        assert_eq!(save("trip/c/d.jpg"), main.join("trip").join("c").join("d.jpg"));
        assert_eq!(save("trip/b.jpg"), main.join("trip").join("b (1).jpg"));
        let info = |name: &str, size, modified| FileInfo { name: name.into(), size, modified };
        assert_eq!(saver.existing(&info("a.txt", 1, 5)), None);
        assert_eq!(saver.existing(&info("a.txt", 5, 5)), Some(main.join("a.txt")));
        assert_eq!(saver.existing(&info("a.txt", 5, 6)), None);
        // Two transfers bring the same file at once, and one of them is given up.
        let film = info("film.mp4", 9, 9);
        let (first, second) = (saver.claim("x", &film), saver.claim("x", &film));
        assert_ne!(first.path(), second.path());
        fs::write(first.path(), "1").unwrap();
        fs::write(second.path(), "2").unwrap();
        let kept = first.path().to_path_buf();
        drop(second);
        saver.discard("x", &film);
        assert_eq!(fs::read_dir(main.join(PARTS)).unwrap().count(), 1);
        clear_parts(&main, Duration::ZERO);
        assert!(kept.exists(), "still being written");
        drop(first);
        clear_parts(&main, Duration::ZERO);
        assert!(!kept.exists());
        assert!(saver.has_room(&[(&film, 9)]));
        assert!(!saver.has_room(&[(&film, 1 << 60)]));
        #[cfg(windows)]
        assert!(fs::read_to_string(main.join("a.txt:Zone.Identifier")).unwrap().contains("ZoneId=3"));
        saver.tidy();
        assert!(!main.join(PARTS).exists());
    }
}
