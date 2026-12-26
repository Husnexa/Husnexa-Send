<p align="center"><img src="docs/social-preview.png" alt="Husnexa Send: files between your PC and phone, nearby or far away" width="760"></p>

# Husnexa Send

[![Tests](https://github.com/Husnexa/Husnexa-Send/actions/workflows/tests.yml/badge.svg)](https://github.com/Husnexa/Husnexa-Send/actions/workflows/tests.yml)

Send files, folders, photos, text and apps between a Windows PC and an Android phone. Free, no account, no ads.

**Crafted by M. Husnan** · [اردو میں طریقہ](GUIDE-URDU.md)

## Download

| Device | File |
| --- | --- |
| **Windows 10 and 11** (64 bit) | [**HusnexaSend-Setup.exe**](https://github.com/Husnexa/Husnexa-Send/releases/latest/download/HusnexaSend-Setup.exe) |
| **Android 7 and later** | [**HusnexaSend-arm64-v8a.apk**](https://github.com/Husnexa/Husnexa-Send/releases/latest/download/HusnexaSend-arm64-v8a.apk) |
| Very old Android phones (32 bit) | [HusnexaSend-armeabi-v7a.apk](https://github.com/Husnexa/Husnexa-Send/releases/latest/download/HusnexaSend-armeabi-v7a.apk) |

**On the phone:** point the camera at this code. It always opens the newest version.

<p align="center"><img src="docs/qr-download.png" alt="QR code that downloads the Android app" width="220"></p>

- **Android** asks once whether you allow installing from this source. Allow it for the browser you used.
- **Windows** may say that it does not know the app yet. Choose *More info*, then *Run anyway*.
- The first time, Windows asks whether the app may use the network. Allow it, or other devices cannot find your PC.

## How to use it

### 1. Nearby, on the same Wi-Fi

<p align="center"><img src="docs/guide-near-english.gif" alt="A phone sends a file to a PC on the same Wi-Fi" width="480"></p>

1. Open Husnexa Send on the other device. Both need the same Wi-Fi.
2. Choose what to send, then tap the other device.
3. The other person taps **Accept**. Only then do the files go.

### 2. Far away, in another city or country

<p align="center"><img src="docs/guide-far-english.gif" alt="A phone sends a file to a phone far away with a code" width="480"></p>

1. Tap **Send far away** and choose the files. You get a code.
2. Give the code to the other person, for example in a chat.
3. They tap **Receive with a code**, enter the code and accept the files.
4. Both devices need internet. Keep the app open until the files have arrived.

### 3. The other person does not have the app

<p align="center"><img src="docs/guide-web-english.gif" alt="A PC shows a QR code, a phone scans it and gets the file in the browser" width="480"></p>

1. To give files, choose them first. Then tap **Without the app**: a QR code appears.
2. The other person scans it with the phone camera. A page opens in the browser.
3. There they can get your files or send you some. Both devices need the same Wi-Fi.

The same guide, with the moving pictures, is in the app: *Settings → How to use the app*.

## What it can do

- The same app on the PC and on the phone.
- It asks before it receives files. You can allow single devices to send without asking, and switch that off again:
  *Settings → Receive without asking*.
- Give a friend's device your own name for it with the pencil next to it. Only you see that name.
- A broken transfer goes on by itself where it stopped.
- Drop files on the window, use *Send to* on Windows or *Share* on Android.
- Send an installed app from your phone to another phone.
- Light and dark, in 20 languages: English, العربية, বাংলা, 简体中文, Français, Deutsch, हिन्दी, Bahasa Indonesia, Italiano,
  日本語, 한국어, فارسی, Polski, Português, Roman Urdu, Русский, Español, Türkçe, اردو, Tiếng Việt.
- It looks for updates by itself and only installs files that carry the maker's signature.

## Pictures

| Home | Someone sends you files |
| --- | --- |
| <img src="docs/pc-home.png" alt="Home page on the PC" width="420"> | <img src="docs/pc-question.png" alt="The question before receiving, on the PC" width="420"> |

| My files | Urdu, dark |
| --- | --- |
| <img src="docs/pc-files.png" alt="List of files on the PC" width="420"> | <img src="docs/pc-urdu-dark.png" alt="Home page in Urdu and dark" width="420"> |

| Phone | Question | Urdu | Dark |
| --- | --- | --- | --- |
| <img src="docs/phone-en.png" alt="Home page on the phone" width="200"> | <img src="docs/phone-question-en.png" alt="The question on the phone" width="200"> | <img src="docs/phone-ur.png" alt="Home page in Urdu on the phone" width="200"> | <img src="docs/phone-dark.png" alt="Dark home page on the phone" width="200"> |

*The devices and files in the pictures are made up.*

## Privacy

- No account and no ads. Your files are not stored on any server.
- Files between two devices with the app travel encrypted. Far away, they go directly when the networks allow it; otherwise
  they pass, still encrypted, through a public relay of
  [n0](https://www.iroh.computer), the makers of iroh. It cannot read them, but like any server it sees the internet
  addresses of both devices.
- The browser page for people without the app is not encrypted. Use it only on a Wi-Fi you trust.

## The other device does not appear?

- Are both on the same Wi-Fi? A guest Wi-Fi often keeps devices apart.
- In the settings of the other device, **Others can see this device** must be switched on.
- If that does not help, tap **+** and type the address of the other device.

## For developers

The app is written in Flutter, its engine in Rust. Both talk to each other through a small C interface.

| Folder | What is inside |
| --- | --- |
| `engine` | Finding devices, sending, receiving, codes, the browser page and checking updates (Rust) |
| `husnexa` | The app for Windows and Android (Flutter) |
| `installer` | The Windows setup (Inno Setup) |
| `tools` | Building, icons, licence texts |

You need Flutter 3.41.9, Rust (the version in `rust-toolchain.toml` comes by itself) and Python 3.11. For Windows also the
Visual Studio 2022 C++ build tools and Inno Setup 6, for Android JDK 17 and the Android SDK with its NDK.

    cd husnexa
    flutter pub get
    cd ..
    py -3.11 tools/build.py windows installer
    py -3.11 tools/build.py android

The tests:

    cargo test --release -p husnexa_engine
    cd husnexa
    flutter test

The app only installs updates that carry the maker's signature. That key is not in this repository, so a build of your own
cannot replace the released app. If you publish your own version, give it another name, another app id, your own key in
`engine/src/release.rs` and your own address in `husnexa/lib/update.dart`.

Ideas, fixes and better translations are welcome: see [CONTRIBUTING](CONTRIBUTING.md). Found a security problem? See
[SECURITY](SECURITY.md).

## Support

support@husnexa.pk, or write under [Issues](https://github.com/Husnexa/Husnexa-Send/issues).

Website: **[husnexa.pk/apps/send](https://husnexa.pk/apps/send/)**

## License

The code is under the [MIT License](LICENSE), © 2026 M. Husnan.

The names *Husnexa* and *Husnexa Send* and the HX logo are not part of it: see [TRADEMARKS](TRADEMARKS.md). The libraries
the app uses keep their own licences: see [THIRD-PARTY](THIRD-PARTY.md).
