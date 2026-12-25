# Libraries

Husnexa Send uses these libraries. They belong to their authors and keep their own licences, which all allow this use.

| Library | Used for | Licence |
| --- | --- | --- |
| [Flutter](https://github.com/flutter/flutter) | the app | BSD-3-Clause |
| [crypto](https://pub.dev/packages/crypto), [ffi](https://pub.dev/packages/ffi) | checksums, talking to the engine | BSD-3-Clause |
| [qr](https://pub.dev/packages/qr) | QR codes | BSD-3-Clause |
| [iroh](https://github.com/n0-computer/iroh), [noq](https://github.com/n0-computer/noq) | the connection over the internet | MIT or Apache-2.0 |
| [rustls](https://github.com/rustls/rustls), [tokio-rustls](https://github.com/rustls/tokio-rustls) | encryption nearby | MIT or Apache-2.0 |
| [tokio](https://github.com/tokio-rs/tokio), tokio-stream, [bytes](https://github.com/tokio-rs/bytes) | doing several things at once | MIT |
| [axum](https://github.com/tokio-rs/axum) | the page in the browser | MIT |
| [blake3](https://github.com/BLAKE3-team/BLAKE3) | checksums | CC0-1.0 or Apache-2.0 |
| [serde](https://github.com/serde-rs/serde), serde_json | messages | MIT or Apache-2.0 |
| anyhow, fs4, if-addrs, libc, percent-encoding, rand, socket2 | small helpers | MIT or Apache-2.0 or BSD-3-Clause |

These bring others with them; `Cargo.lock` and `husnexa/pubspec.lock` list every one. The full licence texts travel inside
every build, in `husnexa/assets/licenses.json` and in Flutter's `NOTICES`, and must stay there. After a change of the
engine's libraries, `tools/licenses.py` collects them again.

The files in `husnexa/windows` and `husnexa/android` started from Flutter's templates.
