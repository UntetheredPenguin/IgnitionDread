#!/bin/bash
# Double-click this file once. It puts Orbitals into your Applications folder and everything it needs into the folder IgnitionDread in your home folder (v0.0.25).
# Orbitals then opens and asks for your game file. Later versions are installed from Orbitals itself: Build and update.
cd "$(dirname "$0")" || exit 1
bash pipeline/oneapp.sh install; rc=$?
echo; [ $rc = 0 ] && echo "Done. You can close this window." || echo "Orbitals was not installed. The reason is shown above."
exit $rc
