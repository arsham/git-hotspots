# git-hotspots-bin local dogfood package

This directory contains the unpublished Arch package template. From the
repository root, run `./tools/package-arch.sh` to build and check the package;
the command prints its output path. It uses the native release archive and
requires a clean exact release tag or a valid `GIT_HOTSPOTS_VERSION`. Dirty Git
checkouts are rejected. Neither the archive nor package command publishes or
installs anything.

For validation, extract the printed package into a disposable directory and
run its binary there. Do not require privileged installation or overwrite an
existing user-managed command.
