<div align="center">
  <h1>xhisper <i>/ˈzɪspər/</i></h1>
  <img src="demo.gif" alt="xhisper demo" width="300">
  <br><br>
</div>

Dictation at cursor for Linux and macOS.

## Installation

> On macOS, see [macOS](#macos) below.

### Dependencies

<details>
<summary>Arch Linux / Manjaro</summary>
<pre><code>sudo pacman -S pipewire jq curl ffmpeg gcc</code></pre>
</details>

<details>
<summary>Debian / Ubuntu / Linux Mint</summary>
<pre><code>sudo apt update
sudo apt install pipewire jq curl ffmpeg gcc</code></pre>
</details>

<details>
<summary>Fedora / RHEL / AlmaLinux / Rocky</summary>
<pre><code>sudo dnf install -y pipewire pipewire-utils jq curl ffmpeg gcc</code></pre>
</details>

<details>
<summary>OpenSUSE (Leap / Tumbleweed)</summary>
<pre><code>sudo zypper refresh
sudo zypper install pipewire jq curl ffmpeg gcc</code></pre>
</details>

<details>
<summary>Void Linux</summary>
<pre><code>sudo xbps-install -S
sudo xbps-install pipewire jq curl ffmpeg gcc</code></pre>
</details>

**Note:** `wl-clipboard` (Wayland) or `xclip` (X11) required for non-ASCII but usually pre-installed.

### Setup

1. **Add user to input group** to access `/dev/uinput`:
```sh
sudo usermod -aG input $USER
```
Then **log out and log back in** (restart is safer) for the group change to take effect.

Check by running:

```sh
groups
```

You should see `input` in the output.

2. **Get a Groq API key** from [console.groq.com](https://console.groq.com) (free tier available) and add to `~/.env`:
```sh
GROQ_API_KEY=<your_API_key>
```

3. Clone the repository and install:
```sh
git clone --depth 1 https://github.com/imaginalnika/xhisper.git
cd xhisper && make
sudo make install
```

4. Bind `xhisper` binary to your favorite key:

<details>
<summary>keyd</summary>

```ini
[main]
capslock = layer(dictate)

[dictate:C]
d = macro(xhisper)
```
</details>

<details>
<summary>sxhkd</summary>

```
super + d
    xhisper
```
</details>

<details>
<summary>i3 / sway</summary>

```
bindsym $mod+d exec xhisper
```
</details>

<details>
<summary>Hyprland</summary>

```
bind = $mainMod, D, exec, xhisper
```
</details>

<details>
<summary>Gnome</summary>

```sh
# In your terminal:

name="xhisper"
binding="<CTRL><SHIFT>X"
action="/usr/local/bin/xhisper"

media_keys=org.gnome.settings-daemon.plugins.media-keys
custom_kbd=org.gnome.settings-daemon.plugins.media-keys.custom-keybinding
kbd_path=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/$name/
new_bindings=`gsettings get $media_keys custom-keybindings | sed -e"s>'\]>','$kbd_path']>"| sed -e"s>@as \[\]>['$kbd_path']>"`
gsettings set $media_keys custom-keybindings "$new_bindings"
gsettings set $custom_kbd:$kbd_path name "$name"
gsettings set $custom_kbd:$kbd_path binding "$binding"
gsettings set $custom_kbd:$kbd_path command "$action"
```
</details>

---

## macOS

On macOS, xhisper records via ffmpeg (AVFoundation) and types through CoreGraphics key events. Text is typed as Unicode, so umlauts, accents and emoji work with any keyboard layout. No daemon, no clipboard and no input switch key are needed.

1. **Install dependencies** ([Homebrew](https://brew.sh)) and the Xcode Command Line Tools:
```sh
brew install ffmpeg jq
xcode-select --install
```

2. **Get a Groq API key** from [console.groq.com](https://console.groq.com) and add it to `~/.env`:
```sh
GROQ_API_KEY=<your_API_key>
```

3. **Build and install:**
```sh
git clone --depth 1 https://github.com/imaginalnika/xhisper.git
cd xhisper && make
sudo make install
```

4. **Bind `xhisper` to a key:**

<details>
<summary>skhd</summary>

```
cmd + shift - d : /usr/local/bin/xhisper
```
</details>

<details>
<summary>Hammerspoon</summary>

```lua
hs.hotkey.bind({"cmd", "shift"}, "D", function()
  hs.task.new("/usr/local/bin/xhisper", nil):start()
end)
```
</details>

5. **Grant permissions** to the app that launches xhisper (skhd, Hammerspoon, Terminal, ...) in *System Settings → Privacy & Security*:
   - **Accessibility**: required to type text. Without it, key events are silently dropped.
   - **Microphone**: macOS asks on the first recording.

**Microphone selection:** xhisper uses the system default input. To use another device, list the available ones and set `audio-device` in your config (name or index):
```sh
ffmpeg -f avfoundation -list_devices true -i ""
```

---

## Usage

Simply run `xhisper` twice (via your favorite keybinding):
- **First run**: Starts recording
- **Second run**: Stops and transcribes

The transcription will be typed at your cursor position.

**View logs:**
```sh
xhisper --log
```

**German (QWERTZ) layout:**

Supported natively, including `ä ö ü ß` without the clipboard. On X11 the layout is detected automatically via `setxkbmap`; otherwise set `keyboard-layout : de` (or `de-nodeadkeys`) in your config.

**Other non-QWERTY layouts:**

For other non-QWERTY layouts (e.g. Dvorak, International), set up an input switch key to QWERTY (e.g. rightalt). Then instead of binding to `xhisper`, bind to:
```sh
xhisper --<your-input-switch-key>
```

**Available input switch keys:** `--leftalt`, `--rightalt`, `--leftctrl`, `--rightctrl`, `--leftshift`, `--rightshift`, `--super`

Key chords (like ctrl-space) not available yet.

---

## Local Transcription

Instead of the Groq API, xhisper can transcribe fully offline with [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and Whisper Large V3 Turbo. No API key is needed.

1. **Build whisper.cpp** (provides `whisper-server`):
```sh
git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git
cd whisper.cpp
cmake -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF                   # CPU
# cmake -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_VULKAN=1  # AMD/Intel GPU
# cmake -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_CUDA=1    # NVIDIA GPU
cmake --build build -j --target whisper-server
sudo install -m 755 build/bin/whisper-server /usr/local/bin/
```
Vulkan needs `glslc`, `libvulkan-dev` and `spirv-headers` (Debian/Ubuntu package names). When switching options, delete `build/` first, since CMake keeps them cached. On macOS skip the build and run `brew install whisper.cpp` instead; it ships `whisper-server` with Metal GPU support. The first start compiles the Metal shaders and takes ~20 s, later starts are fast.

2. **Download the model** (~550 MB, into `~/.local/share/xhisper/models`):
```sh
make model                          # large-v3-turbo-q5_0
make model MODEL=large-v3-turbo     # unquantized, ~1.6 GB
```

3. **Enable it** in `~/.config/xhisper/xhisperrc`:
```
transcription-backend : local
language              : de
```

xhisper starts `whisper-server` on `127.0.0.1:8178` when you begin recording, so the model loads while you speak and stays in memory for later runs. Stop it with `pkill whisper-server`. Server output goes to `/tmp/xhisper-whisper-server.log`.

## Configuration

Configuration is read from `~/.config/xhisper/xhisperrc`:

```sh
mkdir -p ~/.config/xhisper
cp default_xhisperrc ~/.config/xhisper/xhisperrc
```

## Troubleshooting

**Terminal Applications (Linux)**: Clipboard paste uses Ctrl+V, which doesn't work in terminal emulators (they require Ctrl+Shift+V). Temporary workaround is to remap Ctrl+V to paste in your terminal emulator's settings. Note that *this limitation only affects international/Unicode characters*. ASCII characters (a-z, A-Z, 0-9, punctuation) are typed directly and doesn't care whether terminal or not.

**Non-ASCII Transcription**: Increase non-ascii-*-delay to give the transcription longer timing buffer.

---

<p align="center">
  <em>Low complexity dictation for Linux and macOS</em>
</p>
