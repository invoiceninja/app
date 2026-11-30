#!/usr/bin/env bash

set -euo pipefail

git clone --depth 1 --branch stable \
    https://github.com/flutter/flutter.git \
    "$HOME/flutter"

export PATH="$HOME/flutter/bin:$PATH"

flutter pub get
flutter build web --release
