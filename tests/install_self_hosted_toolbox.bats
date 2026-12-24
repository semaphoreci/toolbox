#!/usr/bin/env bats

load "support/bats-support/load"
load "support/bats-assert/load"

setup() {
  TEST_HOME=$(mktemp -d)
  sed -n '/^echo "Routing Bitbucket SSH/,/^fi$/p' "$BATS_TEST_DIRNAME/../install-self-hosted-toolbox" > "$TEST_HOME/bitbucket-ssh.sh"

  # Fake commands, so the installer changes nothing outside of TEST_HOME.
  mkdir -p "$TEST_HOME/bin" "$TEST_HOME/.toolbox"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_HOME/bin/sudo"
  printf '#!/bin/sh\necho user\n' > "$TEST_HOME/bin/whoami"
  printf '#!/bin/sh\necho 26\n' > "$TEST_HOME/bin/erl"
  chmod +x "$TEST_HOME/bin/"*
  cp "$BATS_TEST_DIRNAME/../libappend" "$TEST_HOME/.toolbox/"
  echo 'echo "toolbox loaded"' > "$TEST_HOME/.toolbox/toolbox"
}

teardown() {
  rm -rf "$TEST_HOME"
}

route_bitbucket_ssh() {
  HOME="$TEST_HOME" bash -c 'source "$1"; source "$2"' _ "$BATS_TEST_DIRNAME/../libappend" "$TEST_HOME/bitbucket-ssh.sh"
}

install_self_hosted_toolbox() {
  HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" bash "$BATS_TEST_DIRNAME/../install-self-hosted-toolbox"
}

load_bash_profile() {
  HOME="$TEST_HOME" bash --noprofile --norc -c 'source ~/.bash_profile; echo "MY_VAR=$MY_VAR"'
}

@test "install-self-hosted-toolbox: routes bitbucket.org to ssh.bitbucket.org and keeps host key checking" {
  run route_bitbucket_ssh
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
  assert_line "hostkeyalias bitbucket.org"
  refute_line "stricthostkeychecking false"
  refute_line "userknownhostsfile /dev/null"
}

@test "install-self-hosted-toolbox: adds the Bitbucket SSH routing only once" {
  route_bitbucket_ssh
  run route_bitbucket_ssh
  assert_output --partial "Bitbucket SSH routing is already in"

  run grep -c "^Host bitbucket.org$" "$TEST_HOME/.ssh/config"
  assert_output "1"
}

@test "install-self-hosted-toolbox: routes an existing Host bitbucket.org entry and keeps its settings" {
  mkdir -p "$TEST_HOME/.ssh"
  printf 'Host github.com bitbucket.org\n  IdentityFile ~/.ssh/deploy_key\n' > "$TEST_HOME/.ssh/config"

  run route_bitbucket_ssh
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
  assert_line "identityfile ~/.ssh/deploy_key"
}

@test "install-self-hosted-toolbox: keeps a HostName the existing entry sets" {
  mkdir -p "$TEST_HOME/.ssh"
  printf 'Host bitbucket.org\n  HostName 10.0.0.5\n' > "$TEST_HOME/.ssh/config"

  run route_bitbucket_ssh
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_line "hostname 10.0.0.5"
}

@test "install-self-hosted-toolbox: keeps existing hosts when the SSH config has no trailing newline" {
  mkdir -p "$TEST_HOME/.ssh"
  printf 'Host github.com\n  UserKnownHostsFile=/dev/null' > "$TEST_HOME/.ssh/config"

  run route_bitbucket_ssh
  assert_success

  run ssh -G -F "$TEST_HOME/.ssh/config" github.com
  assert_success
  assert_line "hostname github.com"

  run ssh -G -F "$TEST_HOME/.ssh/config" bitbucket.org
  assert_success
  assert_line "hostname ssh.bitbucket.org"
}

@test "install-self-hosted-toolbox: loads the toolbox when .bash_profile has no trailing newline" {
  printf 'export MY_VAR=value' > "$TEST_HOME/.bash_profile"

  run install_self_hosted_toolbox
  assert_success

  run load_bash_profile
  assert_success
  assert_line "toolbox loaded"
  assert_line "MY_VAR=value"
}

@test "install-self-hosted-toolbox: loads the toolbox when .bash_profile has a trailing newline" {
  printf 'export MY_VAR=value\n' > "$TEST_HOME/.bash_profile"

  run install_self_hosted_toolbox
  assert_success

  run load_bash_profile
  assert_success
  assert_line "toolbox loaded"
  assert_line "MY_VAR=value"
}

@test "install-self-hosted-toolbox: does not append to files with >>" {
  # Use ensure_append_on_new_line from libappend instead.
  run grep -n ">>" "$BATS_TEST_DIRNAME/../install-self-hosted-toolbox"
  assert_failure 1
}

@test "install-self-hosted-toolbox: libappend is included in the self-hosted packages" {
  # Run the copy step of release/create.sh, with TEST_HOME/tmp instead of /tmp.
  ln -s "$(cd "$BATS_TEST_DIRNAME/.." && pwd)" "$TEST_HOME/repo"
  sed -n '/^self_hosted::create_initial_content()/,/^}/p' "$BATS_TEST_DIRNAME/../release/create.sh" |
    sed 's|/tmp/|$HOME/tmp/|g' > "$TEST_HOME/create.sh"
  echo "self_hosted::create_initial_content" >> "$TEST_HOME/create.sh"

  # The status is not checked, because the Windows binaries may not be built.
  run env HOME="$TEST_HOME" SEMAPHORE_GIT_DIR=repo bash "$TEST_HOME/create.sh"

  for platform in Linux Linux-arm Darwin Darwin-arm; do
    run cmp "$BATS_TEST_DIRNAME/../libappend" "$TEST_HOME/tmp/self-hosted-$platform/toolbox/libappend"
    assert_success
  done
}

@test "install-self-hosted-toolbox: stops before installing anything when libappend is missing" {
  mkdir -p "$TEST_HOME/empty/.ssh"

  run env HOME="$TEST_HOME/empty" PATH="$TEST_HOME/bin:$PATH" bash "$BATS_TEST_DIRNAME/../install-self-hosted-toolbox"
  assert_failure 1
  assert_output --partial "Error loading $TEST_HOME/empty/.toolbox/libappend"
  refute_output --partial "installed"
  [ ! -e "$TEST_HOME/empty/.ssh/config" ]
}
