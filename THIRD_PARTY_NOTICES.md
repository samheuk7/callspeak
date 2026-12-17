# Third-Party Notices / 서드파티 고지

CallSpeak itself is released under the [MIT License](LICENSE). The Windows and Linux
packages built by `scripts/package-windows.ps1` and `scripts/package-linux.sh` (PyInstaller)
bundle the libraries below. Each keeps its own license.

CallSpeak 자체는 [MIT 라이선스](LICENSE)입니다. Windows · Linux 설치 패키지(PyInstaller 빌드)에는
아래 라이브러리가 함께 들어가며, 각 라이브러리는 자기 라이선스를 따릅니다.

## Bundled in the Windows / Linux packages

| Component | License | Source |
| --- | --- | --- |
| PySide6 / Qt for Python | LGPL-3.0 (also GPL-2.0 / GPL-3.0 / commercial) | https://doc.qt.io/qtforpython-6/ |
| Qt 6 libraries (shipped inside PySide6) | LGPL-3.0 | https://www.qt.io/licensing/open-source-lgpl-obligations |
| sounddevice | MIT | https://github.com/spatialaudio/python-sounddevice |
| PortAudio (shipped with sounddevice on Windows) | MIT-style PortAudio license | https://www.portaudio.com/license.html |
| NumPy | BSD-3-Clause | https://numpy.org/doc/stable/license.html |
| PyInstaller bootloader | GPL-2.0 with an exception that allows any license for the bundled program | https://pyinstaller.org/en/stable/license.html |
| Python runtime | PSF License | https://docs.python.org/3/license.html |

### LGPL notice for Qt / PySide6

The packages ship PySide6 and the Qt libraries as separate, unmodified shared libraries
(PyInstaller "one-folder" build), so you can replace them with your own build of the same
version. The source code of Qt and PySide6 is available from https://download.qt.io/ and
https://code.qt.io/. The full LGPL-3.0 text is at https://www.gnu.org/licenses/lgpl-3.0.txt
(and GPL-3.0, which it builds on, at https://www.gnu.org/licenses/gpl-3.0.txt).

## Installed separately (not bundled)

These are installed by the user or the system package manager and run as separate programs.

| Component | License | Where it comes from |
| --- | --- | --- |
| BlackHole 2ch (macOS virtual audio driver) | GPL-3.0 | https://existential.audio/blackhole/ or `brew install blackhole-2ch` |
| VB-CABLE (Windows virtual audio driver) | Donationware, VB-Audio license | https://vb-audio.com/Cable/ |
| espeak-ng (Linux speech synthesis, called as a separate program) | GPL-3.0 | Linux distribution packages, https://github.com/espeak-ng/espeak-ng |
| PipeWire / PulseAudio utilities (Linux) | MIT / LGPL-2.1 | Linux distribution packages |

The macOS app uses only Apple system frameworks (AVFoundation, Speech, CoreAudio,
ScreenCaptureKit, SwiftUI, AppKit) and bundles no third-party code.
