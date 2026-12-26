#!/bin/bash
# Opens the whole app and measures every screen. The app is a copy with another identifier and its own home folder:
# it never reads or writes the history, the settings or the models of the user.
#
# Usage: scripts/check_app.sh [name of the report] [screens, separated by commas] [folder for the profiles]
set -u
cd "$(dirname "$0")/.."
CACHE="$HOME/Library/Caches/transcriptor-x-check"
HOME_COPY="$CACHE/home"
REPORT="$CACHE/${1:-report}.txt"
SUPPORT="$HOME_COPY/Library/Application Support"
IDENTIFIER="io.github.alexbernaldo.transcriptorx.check"

mkdir -p "$SUPPORT/Transcriptor/whisper.cpp" "$HOME_COPY/Library/Preferences"
# Copies that take no space (APFS): the lists of models work as in the real app.
if [ ! -d "$SUPPORT/FluidAudio" ]; then
    MODELS="$HOME/Library/Application Support"
    [ -d "$MODELS/FluidAudio" ] && cp -cR "$MODELS/FluidAudio" "$SUPPORT/"
    for folder in whisper.cpp/models diarization voice-isolation; do
        [ -d "$MODELS/Transcriptor/$folder" ] && cp -cR "$MODELS/Transcriptor/$folder" "$SUPPORT/Transcriptor/$folder"
    done
fi
[ -f "$CACHE/silence.m4a" ] || { say -o "$CACHE/a.aiff" "[[slnc 1000]]"; ffmpeg -v error -y -f lavfi -i anullsrc=r=16000:cl=mono -t 10800 -c:a aac -b:a 16k "$CACHE/silence.m4a"; }
if [ ! -f "$CACHE/speech.m4a" ]; then
    say -v "Mónica" -o "$CACHE/a.aiff" "Hola a todos. Hoy repasamos el informe de la semana y las decisiones del equipo. Lo primero es la entrega del lunes, que depende del presupuesto. Después hablamos con el cliente y cerramos la fecha."
    ffmpeg -v error -y -stream_loop 59 -i "$CACHE/a.aiff" -ar 16000 -ac 1 -c:a aac "$CACHE/speech.m4a"
fi
rm -f "$CACHE/a.aiff" "$REPORT"

for home in "$HOME" "$HOME_COPY"; do
    CFFIXED_USER_HOME="$home" defaults delete "$IDENTIFIER" >/dev/null 2>&1
    CFFIXED_USER_HOME="$home" defaults write "$IDENTIFIER" onboarding.completed -bool true
    CFFIXED_USER_HOME="$home" defaults write "$IDENTIFIER" app_ui_language es
    CFFIXED_USER_HOME="$home" defaults write "$IDENTIFIER" SUEnableAutomaticChecks -bool false
    CFFIXED_USER_HOME="$home" defaults write "$IDENTIFIER" SUHasLaunchedBefore -bool true
    CFFIXED_USER_HOME="$home" defaults write "$IDENTIFIER" ApplePersistenceIgnoreState -bool true
done

export TEST_RUNNER_CFFIXED_USER_HOME="$HOME_COPY" TEST_RUNNER_TX_FULL_APP="$HOME_COPY" TEST_RUNNER_TX_REPORT="$REPORT"
export TEST_RUNNER_TX_SILENCE="$CACHE/silence.m4a" TEST_RUNNER_TX_SPEECH="$CACHE/speech.m4a" TEST_RUNNER_TX_ONLY="${2:-}" TEST_RUNNER_TX_PROFILE="${3:-}"
xcodebuild -project TranscriptorNative.xcodeproj -scheme TranscriptorNative -configuration Release ENABLE_TESTABILITY=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=YES \
    TX_IDENTIFIER_SUFFIX=.check -destination "platform=macOS,arch=arm64" -derivedDataPath "$CACHE/build" \
    -only-testing:TranscriptorNativeTests/FullAppTests test > "$CACHE/log.txt" 2>&1
grep -E "error: |\*\* TEST (SUCC|FAIL)|Restarting after" "$CACHE/log.txt" | sort -u | cut -c1-260
# Xcode only writes the reasons in its own file of results.
xcrun xcresulttool get test-results tests --path "$(ls -td "$CACHE"/build/Logs/Test/*.xcresult | head -1)" \
    | grep -B2 '"Failure Message"' | sed -n 's/.*"name" : "\(.*\)",*$/\1/p' | cut -c1-260
cat "$REPORT"
