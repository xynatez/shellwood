#!/bin/bash
cd /home/claude/shellwood || exit 1
exec >> logs/full-build.log 2>&1
echo "############################################################"
echo "### resume: packages(repair) + includes + hooks + iso  $(date -Is)"
echo "############################################################"
./build.sh packages includes hooks finalize squash iso
echo "### finished rc=$? $(date -Is)"
