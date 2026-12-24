#!/usr/bin/env bats

load "support/bats-support/load"
load "support/bats-assert/load"

setup() {
  TEST_HOME=$(mktemp -d)

  # Fake commands, so the installer changes nothing outside of TEST_HOME.
  mkdir -p "$TEST_HOME/bin" "$TEST_HOME/.toolbox" "$TEST_HOME/.ssh"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_HOME/bin/sudo"
  printf '#!/bin/sh\necho user\n' > "$TEST_HOME/bin/whoami"
  printf '#!/bin/sh\necho 26\n' > "$TEST_HOME/bin/erl"
  chmod +x "$TEST_HOME/bin/"*
  cp "$BATS_TEST_DIRNAME/../libappend" "$TEST_HOME/.toolbox/"
}

teardown() {
  rm -rf "$TEST_HOME"
}

install_toolbox() {
  HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" bash "$BATS_TEST_DIRNAME/../install-toolbox"
}

@test "install-toolbox: bitbucket.org SSH connects to ssh.bitbucket.org" {
  run ssh -G -F "$HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
  assert_line "stricthostkeychecking false"
  assert_line "userknownhostsfile /dev/null"
}

@test "install-toolbox: ssh.bitbucket.org skips host key checking" {
  run ssh -G -F "$HOME/.ssh/config" ssh.bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
  assert_line "stricthostkeychecking false"
  assert_line "userknownhostsfile /dev/null"
}

@test "install-toolbox: github.com host is unchanged" {
  run ssh -G -F "$HOME/.ssh/config" github.com
  assert_success
  assert_line "hostname github.com"
  assert_line "stricthostkeychecking false"
  assert_line "userknownhostsfile /dev/null"
}

@test "install-toolbox: keeps existing hosts when the SSH config has no trailing newline" {
  printf 'Host github.com\n  UserKnownHostsFile=/dev/null' > "$TEST_HOME/.ssh/config"

  run install_toolbox
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" github.com
  assert_success
  assert_line "hostname github.com"

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
}

@test "install-toolbox: keeps the SSH config valid when it has no trailing newline" {
  printf 'Host example.com\n  HostName 10.0.0.5' > "$TEST_HOME/.ssh/config"

  run install_toolbox
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" example.com
  assert_success
  assert_line "hostname 10.0.0.5"
}

@test "install-toolbox: keeps existing hosts when the SSH config has a trailing newline" {
  printf 'Host example.com\n  HostName 10.0.0.5\n' > "$TEST_HOME/.ssh/config"

  run install_toolbox
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" example.com
  assert_success
  assert_line "hostname 10.0.0.5"

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
}

@test "install-toolbox: does not append to files with >>" {
  # Use ensure_append_on_new_line from libappend instead.
  run grep -n ">>" "$BATS_TEST_DIRNAME/../install-toolbox"
  assert_failure 1
}

@test "install-toolbox: stops before installing anything when libappend is missing" {
  mkdir -p "$TEST_HOME/empty/.ssh"

  run env HOME="$TEST_HOME/empty" PATH="$TEST_HOME/bin:$PATH" bash "$BATS_TEST_DIRNAME/../install-toolbox"
  assert_failure 1
  assert_output --partial "Error loading $TEST_HOME/empty/.toolbox/libappend"
  refute_output --partial "installed"
  [ ! -e "$TEST_HOME/empty/.ssh/config" ]
}
