#!/usr/bin/env bash
# `impl` is a link to a folder outside the app.
set -e
mv impl "../$(basename "$PWD").elsewhere"; ln -s "../$(basename "$PWD").elsewhere" impl
