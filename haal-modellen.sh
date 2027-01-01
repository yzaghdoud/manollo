#!/bin/zsh
# Haalt de spraakmotor (transcribe.cpp 0.6.0, MIT) en de modellen op en controleert elk bestand. Wat er al staat wordt overgeslagen.
set -eu; cd "$(dirname "$0")"; mkdir -p Modellen DerivedData/deel
haal() { # naam, adres, sha256
  [[ -f $1 ]] && { echo "$1 is er al"; return }
  # Niet in Modellen zelf: die map gaat in zijn geheel de app in.
  D=DerivedData/deel/${1:t}; curl -fL --retry 5 -C - -o "$D" "$2"; [[ $(shasum -a 256 "$D" | cut -d' ' -f1) == $3 ]] || { echo "$1 klopt niet"; exit 1 }; mv "$D" "$1"
}
H=https://huggingface.co/handy-computer
haal Modellen/Nemotron-3-Diarization-Q8_0.gguf $H/Nemotron-3-Diarization-gguf/resolve/dfb4385f5adcd8a108821404b787dbf3835b4590/Nemotron-3-Diarization-Q8_0.gguf 8bb6dbb3de10c94f2b413e83e0219f6a7c4a86e3a9be3074e2b46e17b9770028
haal Modellen/cohere-transcribe-2.0-Q8_0.gguf $H/cohere-transcribe-2.0-gguf/resolve/c5ee570b152bafdede71a08da15a10526d889209/cohere-transcribe-2.0-Q8_0.gguf 5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca
if [[ ! -d Spraak/Motor.xcframework ]]; then
  T=$(mktemp -d); haal $T/motor.zip https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd
  unzip -q $T/motor.zip -d $T; DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -create-xcframework -framework $T/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework -output Spraak/Motor.xcframework
fi
