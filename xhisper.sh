#!/bin/bash

# xhisper v1.0
# Dictate anywhere in Linux and macOS. Transcription at your cursor.
# - Transcription via Groq Whisper API or locally via whisper.cpp (whisper-server)

# Configuration (see default_xhisperrc or ~/.config/xhisper/xhisperrc):
# - long-recording-threshold : threshold for using large vs turbo model (seconds)
# - transcription-prompt : context words for better Whisper accuracy
# - silence-threshold : max volume in dB to consider silent (e.g., -50)
# - silence-percentage : percentage of recording that must be silent (e.g., 95)
# - non-ascii-initial-delay : sleep after first non-ASCII paste (seconds)
# - non-ascii-default-delay : sleep after subsequent non-ASCII pastes (seconds)
# - keyboard-layout : auto (default), us, de, de-nodeadkeys
# - audio-device : (macOS) AVFoundation audio input, name or index (default: system default)
# - transcription-backend : groq (default) or local
# - language : ISO-639-1 code (e.g. de, en) or auto
# - local-model : path to a whisper.cpp ggml model (local backend)
# - local-server : whisper-server binary (local backend)
# - local-port : port whisper-server listens on, bound to 127.0.0.1 (local backend)
# - local-threads : CPU threads for whisper-server, auto = whisper.cpp default (local backend)

# Requirements (Linux):
# - pipewire, pipewire-utils (audio)
# - wl-clipboard (Wayland) or xclip (X11) for clipboard
# - jq, curl, ffmpeg (processing)
# - whisper.cpp (whisper-server) + ggml model for the local backend
# - make to build, sudo make install to install
#
# Requirements (macOS):
# - ffmpeg (audio + processing, e.g. via Homebrew), jq, curl
# - brew install whisper.cpp + ggml model for the local backend
# - Xcode Command Line Tools to build, sudo make install to install
# - Accessibility + Microphone permission for the app that launches xhisper

OS="$(uname -s)"

if [ "$OS" = "Darwin" ]; then
  # Hotkey daemons (skhd, Hammerspoon, ...) often run with a minimal PATH
  # Also add the script's own directory so xhispertool is found next to it
  export PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd):/opt/homebrew/bin:/usr/local/bin:$PATH"
fi

[ -f "$HOME/.env" ] && source "$HOME/.env"

# Parse command-line arguments
LOCAL_MODE=0
WRAP_KEY=""
for arg in "$@"; do
  case "$arg" in
    --local)
      LOCAL_MODE=1
      ;;
    --log)
      if [ -f "/tmp/xhisper.log" ]; then
        cat /tmp/xhisper.log
      else
        echo "No log file found at /tmp/xhisper.log" >&2
      fi
      exit 0
      ;;
    --leftalt|--rightalt|--leftctrl|--rightctrl|--leftshift|--rightshift|--super)
      if [ -n "$WRAP_KEY" ]; then
        echo "Error: Multiple wrap keys not yet supported" >&2
        exit 1
      fi
      WRAP_KEY="${arg#--}"
      ;;
    *)
      echo "Error: Unknown option '$arg'" >&2
      echo "Usage: xhisper [--local] [--log] [--leftalt|--rightalt|--leftctrl|--rightctrl|--leftshift|--rightshift|--super]" >&2
      exit 1
      ;;
  esac
done

# Set binary paths based on local mode
if [ "$LOCAL_MODE" -eq 1 ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  XHISPERTOOL="$SCRIPT_DIR/xhispertool"
  XHISPERTOOLD="$SCRIPT_DIR/xhispertoold"
else
  XHISPERTOOL="xhispertool"
  XHISPERTOOLD="xhispertoold"
fi

RECORDING="/tmp/xhisper.wav"
LOGFILE="/tmp/xhisper.log"
if [ "$OS" = "Darwin" ]; then
  PROCESS_PATTERN="ffmpeg.*avfoundation.*$RECORDING"
else
  PROCESS_PATTERN="pw-record.*$RECORDING"
fi

# Default configuration
long_recording_threshold=1000
transcription_prompt=""
silence_threshold=-50
silence_percentage=95
non_ascii_initial_delay=0.1
non_ascii_default_delay=0.025
keyboard_layout=auto
audio_device="default"
transcription_backend=groq
language=auto
local_model="${XDG_DATA_HOME:-$HOME/.local/share}/xhisper/models/ggml-large-v3-turbo-q5_0.bin"
local_server=whisper-server
local_port=8178
local_threads=auto

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/xhisper/xhisperrc"

if [ -f "$CONFIG_FILE" ]; then
  while IFS=: read -r key value || [ -n "$key" ]; do
    # Skip comments and empty lines
    [[ "$key" =~ ^[[:space:]]*# ]] && continue
    [[ -z "$key" ]] && continue

    # Trim whitespace and quotes
    key=$(echo "$key" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    value=$(echo "$value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/^"//;s/"$//')

    case "$key" in
      long-recording-threshold) long_recording_threshold="$value" ;;
      transcription-prompt) transcription_prompt="$value" ;;
      silence-threshold) silence_threshold="$value" ;;
      silence-percentage) silence_percentage="$value" ;;
      non-ascii-initial-delay) non_ascii_initial_delay="$value" ;;
      non-ascii-default-delay) non_ascii_default_delay="$value" ;;
      keyboard-layout) keyboard_layout="$value" ;;
      audio-device) audio_device="$value" ;;
      transcription-backend) transcription_backend="$value" ;;
      language) language="$value" ;;
      local-model) local_model="${value/#\~/$HOME}" ;;
      local-server) local_server="${value/#\~/$HOME}" ;;
      local-port) local_port="$value" ;;
      local-threads) local_threads="$value" ;;
    esac
  done < "$CONFIG_FILE"
fi

# Detect keyboard layout (X11 only via setxkbmap; otherwise falls back to us)
if [ "$keyboard_layout" = "auto" ]; then
  keyboard_layout=us
  if command -v setxkbmap &> /dev/null && [ -n "$DISPLAY" ]; then
    xkb=$(setxkbmap -query 2>/dev/null)
    xkb_layout=$(echo "$xkb" | awk '/^layout:/ {split($2, a, ","); print a[1]}')
    xkb_variant=$(echo "$xkb" | awk '/^variant:/ {split($2, a, ","); print a[1]}')
    if [ "$xkb_layout" = "de" ]; then
      case "$xkb_variant" in
        *nodeadkeys*) keyboard_layout=de-nodeadkeys ;;
        *) keyboard_layout=de ;;
      esac
    fi
  fi
fi
export XHISPER_LAYOUT="$keyboard_layout"

LOCAL_URL="http://127.0.0.1:$local_port"
LOCAL_SERVER_LOG="/tmp/xhisper-whisper-server.log"

case "$transcription_backend" in
  groq)
    if [ -z "$GROQ_API_KEY" ]; then
      echo "Error: GROQ_API_KEY not set. Add 'GROQ_API_KEY=<your_API_key>' to ~/.env" >&2
      exit 1
    fi
    ;;
  local)
    if ! command -v "$local_server" &> /dev/null; then
      echo "Error: whisper-server not found ('$local_server'). Install whisper.cpp or set local-server" >&2
      exit 1
    fi
    if [ ! -f "$local_model" ]; then
      echo "Error: Whisper model not found at '$local_model'. Run 'make model' or set local-model" >&2
      exit 1
    fi
    ;;
  *)
    echo "Error: Unknown transcription-backend '$transcription_backend' (use groq or local)" >&2
    exit 1
    ;;
esac

# Auto-start daemon if not running (Linux only, macOS needs no daemon)
if [ "$OS" != "Darwin" ] && ! pgrep -x xhispertoold > /dev/null; then
    "$XHISPERTOOLD" 2>> /tmp/xhispertoold.log &
    sleep 1  # Give daemon time to start

    # Verify daemon started successfully
    if ! pgrep -x xhispertoold > /dev/null; then
        echo "Error: Failed to start xhispertoold daemon" >&2
        echo "Check /tmp/xhispertoold.log for details" >&2
        exit 1
    fi
fi

# Check if xhispertool is available
if ! command -v "$XHISPERTOOL" &> /dev/null; then
    echo "Error: xhispertool not found" >&2
    echo "Please either:" >&2
    echo "  - Run 'sudo make install' to install system-wide" >&2
    echo "  - Run 'xhisper --local' from the build directory" >&2
    exit 1
fi

# Detect clipboard tool (macOS types Unicode directly, no clipboard needed)
if [ "$OS" = "Darwin" ]; then
    :
elif command -v wl-copy &> /dev/null; then
    CLIP_COPY="wl-copy"
    CLIP_PASTE="wl-paste"
elif command -v xclip &> /dev/null; then
    CLIP_COPY="xclip -selection clipboard"
    CLIP_PASTE="xclip -o -selection clipboard"
else
    echo "Error: No clipboard tool found. Install wl-clipboard or xclip." >&2
    exit 1
fi

press_wrap_key() {
  if [ -n "$WRAP_KEY" ]; then
    "$XHISPERTOOL" "$WRAP_KEY"
  fi
}

paste() {
  local text="$1"
  press_wrap_key
  if [ "$OS" = "Darwin" ]; then
    # Types any Unicode text directly, independent of keyboard layout
    "$XHISPERTOOL" typestr "$text"
    press_wrap_key
    return
  fi
  # Type character by character
  # Use xhispertool type for ASCII (32-126), clipboard+paste for Unicode
  for ((i=0; i<${#text}; i++)); do
    local char="${text:$i:1}"
    local ascii=$(printf '%d' "'$char")

    if [[ $ascii -ge 32 && $ascii -le 126 ]]; then
      # ASCII printable character - use direct key typing (faster)
      "$XHISPERTOOL" type "$char"
    elif [[ "$XHISPER_LAYOUT" == de* && "äöüÄÖÜß§°²³µ€" == *"$char"* ]]; then
      # Character has its own key on German layout - type directly
      "$XHISPERTOOL" type "$char"
    else
      # Unicode or special character - use clipboard
      echo -n "$char" | $CLIP_COPY
      "$XHISPERTOOL" paste
      # On first character (more error-prone), sleep longer
      [ "$i" -eq 0 ] && sleep "$non_ascii_initial_delay" || sleep "$non_ascii_default_delay"
    fi
  done
  press_wrap_key
}

delete_n_chars() {
  local n="$1"
  if [ "$OS" = "Darwin" ]; then
    "$XHISPERTOOL" backspace "$n"
    return
  fi
  for ((i=0; i<n; i++)); do
    "$XHISPERTOOL" backspace
  done
}

# Current time in nanoseconds (BSD date on macOS has no %N)
now_ns() {
  if [ "$OS" = "Darwin" ]; then
    perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1e9'
  else
    date +%s%N
  fi
}

record() {
  if [ "$OS" = "Darwin" ]; then
    local input="$audio_device"
    [[ "$input" == :* ]] || input=":$input"
    ffmpeg -nostdin -hide_banner -loglevel error -y \
      -f avfoundation -i "$input" -ac 1 -ar 16000 "$RECORDING" 2>> "$LOGFILE"
  else
    pw-record --channels=1 --rate=16000 "$RECORDING"
  fi
}

get_duration() {
  local recording="$1"
  ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$recording" 2>/dev/null || echo "0"
}

is_silent() {
  local recording="$1"

  # Use ffmpeg volumedetect to get mean and max volume
  local vol_stats=$(ffmpeg -i "$recording" -af "volumedetect" -f null /dev/null 2>&1 | grep -E "mean_volume|max_volume")
  local max_vol=$(echo "$vol_stats" | grep "max_volume" | awk '{print $5}')

  # If max volume is below threshold, consider it silent
  # Note: ffmpeg reports in dB, negative values (e.g., -50 dB is quiet)
  if [ -n "$max_vol" ]; then
    local is_quiet=$(echo "$max_vol < $silence_threshold" | bc -l)
    [ "$is_quiet" -eq 1 ] && return 0
  fi

  return 1
}

logging_end_and_write_to_logfile() {
  local title="$1"
  local result="$2"
  local logging_start="$3"

  local logging_end=$(now_ns)
  local time=$(echo "scale=3; ($logging_end - $logging_start) / 1000000000" | bc)

  echo "=== $title ===" >> "$LOGFILE"
  echo "Result: [$result]" >> "$LOGFILE"
  echo "Time: ${time}s" >> "$LOGFILE"
}

local_server_ready() {
  curl -s -o /dev/null --max-time 1 "$LOCAL_URL/"
}

# Start whisper-server in the background if it is not running yet. The model
# stays loaded, so only the first transcription pays the loading time.
start_local_server() {
  local_server_ready && return 0
  pgrep -f "$local_server.*--port $local_port" > /dev/null && return 0

  local args=(-m "$local_model" --host 127.0.0.1 --port "$local_port")
  [ "$local_threads" != "auto" ] && args+=(-t "$local_threads")
  nohup "$local_server" "${args[@]}" >> "$LOCAL_SERVER_LOG" 2>&1 < /dev/null &
  disown
}

wait_local_server() {
  # Loading a large model can take a while on first start
  for _ in $(seq 1 120); do
    local_server_ready && return 0
    sleep 0.5
  done
  return 1
}

transcribe_groq() {
  local recording="$1"

  # Use large model for longer recordings, turbo for short ones
  local is_long_recording=$(echo "$(get_duration "$recording") > $long_recording_threshold" | bc -l)
  local model=$([[ $is_long_recording -eq 1 ]] && echo "whisper-large-v3" || echo "whisper-large-v3-turbo")

  local language_args=()
  [ "$language" != "auto" ] && language_args=(-F "language=$language")

  curl -s -X POST "https://api.groq.com/openai/v1/audio/transcriptions" \
    -H "Authorization: Bearer $GROQ_API_KEY" \
    -H "Content-Type: multipart/form-data" \
    -F "file=@$recording" \
    -F "model=$model" \
    "${language_args[@]}" \
    --form-string "prompt=$transcription_prompt"
}

transcribe_local() {
  local recording="$1"

  start_local_server
  if ! wait_local_server; then
    echo '{"error":{"message":"whisper-server did not start, see '"$LOCAL_SERVER_LOG"'"}}'
    return
  fi

  curl -s -X POST "$LOCAL_URL/inference" \
    -F "file=@$recording" \
    -F "response_format=json" \
    -F "temperature=0.0" \
    --form-string "language=$language" \
    --form-string "prompt=$transcription_prompt"
}

transcribe() {
  local recording="$1"
  local logging_start=$(now_ns)

  local response
  if [ "$transcription_backend" = "local" ]; then
    response=$(transcribe_local "$recording")
  else
    response=$(transcribe_groq "$recording")
  fi

  # Whisper returns leading/trailing whitespace and newlines, so join lines and trim
  local transcription=$(echo "$response" | jq -r '.text // empty' 2>/dev/null \
    | tr '\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

  if [ -z "$transcription" ]; then
    local error=$(echo "$response" | jq -r '.error | if type == "object" then .message else . end // empty' 2>/dev/null)
    logging_end_and_write_to_logfile "Transcription failed ($transcription_backend)" "${error:-$response}" "$logging_start"
    return 1
  fi

  logging_end_and_write_to_logfile "Transcription ($transcription_backend)" "$transcription" "$logging_start"

  echo "$transcription"
}

# Main

# Wait until the hotkey's modifiers (e.g. Super+Shift) are released, otherwise
# typed characters combine with them and trigger window manager shortcuts
"$XHISPERTOOL" wait-modifiers

# Find recording process, if so then kill
if pgrep -f "$PROCESS_PATTERN" > /dev/null; then
  pkill -f "$PROCESS_PATTERN"; sleep 0.2 # Buffer for flush
  # Wait (up to 2s) until the recorder has finalized the file
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f "$PROCESS_PATTERN" > /dev/null || break
    sleep 0.2
  done
  delete_n_chars 14 # "(recording...)"

  # Check if recording is silent
  if is_silent "$RECORDING"; then
    paste "(no sound detected)"
    sleep 0.6
    delete_n_chars 19 # "(no sound detected)"
    rm -f "$RECORDING"
    exit 0
  fi

  paste "(transcribing...)"
  TRANSCRIPTION=$(transcribe "$RECORDING")
  TRANSCRIBE_STATUS=$?
  delete_n_chars 17 # "(transcribing...)"

  if [ "$TRANSCRIBE_STATUS" -ne 0 ]; then
    paste "(transcription failed)"
    sleep 1
    delete_n_chars 22 # "(transcription failed)"
    rm -f "$RECORDING"
    echo "Error: transcription failed, see 'xhisper --log'" >&2
    exit 1
  fi

  paste "$TRANSCRIPTION"

  rm -f "$RECORDING"
else
  # No recording running, so start
  # Warm up the local model while the user is speaking
  [ "$transcription_backend" = "local" ] && start_local_server
  sleep 0.2
  paste "(recording...)"
  record || true # Recorder exits non-zero when stopped via signal
fi
