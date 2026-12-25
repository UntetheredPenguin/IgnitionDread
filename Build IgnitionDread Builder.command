#!/bin/bash
# Double-click in Finder to compile and open IgnitionDread Builder.app (v0.0.21).
set -euo pipefail
cd "$(dirname "$0")"
bash tools/build_mac_builder.sh
open "IgnitionDread Builder.app"
