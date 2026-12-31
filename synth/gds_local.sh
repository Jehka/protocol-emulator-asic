#!/usr/bin/env bash
# Run Tiny Tapeout's GDS flow on this computer, with the same versions as the GitHub action.
#   synth/gds_local.sh
# Needs Docker, git, Python 3.11 or newer with venv, about 20 GB of disk and an internet
# connection the first time. If the GitHub build hits its 6-hour limit, the competition allows
# a local build like this one, submitted through Tiny Tapeout's custom GDS action.
# Versions are from TinyTapeout/tt-gds-action, branch ihp-cmos5l.
set -euo pipefail
cd "$(dirname "$0")/.."
LIBRELANE=3.1.0.dev3
PDK_REV=2bbec755dc67ca3db0261c3d6163e15735d66710
export PDK=ihp-sg13cmos5l PDK_ROOT="${PDK_ROOT_TT:-$HOME/.cache/tt-ihp-pdk}"

docker info >/dev/null 2>&1 || { echo "Docker is not running, or this user may not use it. Try: docker info"; exit 1; }
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || { echo "Python 3.11 or newer is needed"; exit 1; }

[ -d tt ] || git clone --depth 1 -b ihp-sg13cmos5l https://github.com/TinyTapeout/tt-support-tools tt
[ -x build/ttvenv/bin/python ] || python3 -m venv build/ttvenv
. build/ttvenv/bin/activate
pip install -q -r tt/requirements.txt "librelane==$LIBRELANE"

if [ "$(cat "$PDK_ROOT/$PDK/SOURCES" 2>/dev/null)" != "IHP-Open-PDK $PDK_REV" ]; then
  echo "Fetching the process kit into $PDK_ROOT"
  mkdir -p "$PDK_ROOT"
  git -C "$PDK_ROOT" init -q
  git -C "$PDK_ROOT" fetch -q --depth 1 https://github.com/IHP-GmbH/IHP-Open-PDK.git "$PDK_REV"
  git -C "$PDK_ROOT" checkout -q FETCH_HEAD
  echo "IHP-Open-PDK $PDK_REV" > "$PDK_ROOT/$PDK/SOURCES"
fi

python tt/tt_tool.py --create-user-config --ihp
time python tt/tt_tool.py --harden --ihp
python tt/tt_tool.py --print-warnings --ihp || true
python tt/tt_tool.py --print-stats --ihp
echo "Layout and reports: runs/wokwi/final"
