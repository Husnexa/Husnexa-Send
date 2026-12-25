"""Builds the app.   py -3.11 tools/build.py windows | installer | android | sign

windows    husnexa/build/windows/x64/runner/Release/HusnexaSend.exe
android    dist/HusnexaSend-<version>-arm64-v8a.apk, armeabi-v7a for old phones, x86_64 for the emulator
installer  dist/HusnexaSend-<version>-Setup.exe from the finished Windows build
sign       a .sig file for everything in dist; the app only installs updates that have one
"""
import os, pathlib, re, shutil, subprocess, sys

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "husnexa"
version = re.search(r"^version: ([\d.]+)", (app / "pubspec.yaml").read_text(encoding="utf-8"), re.M)[1]
home = pathlib.Path.home()
env = dict(os.environ, CI="true")
env["PATH"] = os.pathsep.join([str(home / "develop/flutter/bin"), str(home / ".cargo/bin"), env["PATH"]])
define = f"--dart-define=APP_VERSION={version}"


def run(*command, cwd=root, **more):
    program = shutil.which(str(command[0]), path=env["PATH"])
    subprocess.run([program, *map(str, command[1:])], cwd=cwd, env={**env, **more}, check=True)


def windows():
    run("cargo", "build", "--release", "-p", "husnexa_engine")
    run("flutter", "build", "windows", "--release", "--no-pub", define, cwd=app)


def android():
    sdk = pathlib.Path(env.get("ANDROID_HOME") or pathlib.Path(os.environ["LOCALAPPDATA"]) / "Android/Sdk")
    tools = sorted((sdk / "ndk").iterdir())[-1] / "toolchains/llvm/prebuilt/windows-x86_64/bin"
    abis = {"aarch64-linux-android": "arm64-v8a", "armv7-linux-androideabi": "armeabi-v7a",
            "x86_64-linux-android": "x86_64"}
    for target, abi in abis.items():
        name = target.replace("-", "_")
        clang = str(tools / f"{target.replace('armv7-', 'armv7a-')}24-clang.cmd")
        # Phones with Android 15 and later may use memory pages of 16 KB.
        run("cargo", "build", "--release", "-p", "husnexa_engine", "--target", target, **{
            f"CARGO_TARGET_{name.upper()}_LINKER": clang,
            f"CARGO_TARGET_{name.upper()}_RUSTFLAGS": "-C link-arg=-Wl,-z,max-page-size=16384 -C strip=symbols",
            f"CC_{name}": clang,
            f"AR_{name}": str(tools / "llvm-ar.exe"),
        })
        libs = app / "android/app/src/main/jniLibs" / abi
        libs.mkdir(parents=True, exist_ok=True)
        shutil.copy2(root / "target" / target / "release/libhusnexa_engine.so", libs)
    jdk = pathlib.Path(os.environ["LOCALAPPDATA"]) / "Android/jdk17"
    more = {"ANDROID_HOME": str(sdk)}
    if jdk.exists():
        more["JAVA_HOME"] = str(jdk)
    run("flutter", "build", "apk", "--release", "--no-pub", "--split-per-abi", define,
        "--target-platform", "android-arm64,android-arm,android-x64", cwd=app, **more)
    (root / "dist").mkdir(exist_ok=True)
    for abi in abis.values():
        shutil.copy2(app / f"build/app/outputs/flutter-apk/app-{abi}-release.apk",
                     root / f"dist/HusnexaSend-{version}-{abi}.apk")


def installer():
    runtimes = pathlib.Path(os.environ["ProgramFiles(x86)"]).glob(
        r"Microsoft Visual Studio\2022\*\VC\Redist\MSVC\*\x64\Microsoft.VC143.CRT")
    places = (os.environ["LOCALAPPDATA"] + r"\Programs", os.environ["ProgramFiles(x86)"], os.environ["ProgramFiles"])
    iscc = next(p for p in (pathlib.Path(d) / "Inno Setup 6/ISCC.exe" for d in places) if p.exists())
    run(iscc, "/Qp", f"/DAppVersion={version}", f"/DVcRuntime={sorted(runtimes)[-1]}",
        root / "installer/HusnexaSend.iss")


def sign():
    finished = [f for f in sorted((root / "dist").glob(f"HusnexaSend-{version}-*")) if f.suffix != ".sig"]
    run("cargo", "run", "--release", "-p", "husnexa_engine", "--example", "release", "--",
        root / "husnexa-send-key/release.key", *finished)


for step in sys.argv[1:]:
    {"windows": windows, "android": android, "installer": installer, "sign": sign}[step]()
    print(step, "finished")
