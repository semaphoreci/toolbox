#!/usr/bin/env bats

load "support/bats-support/load"
load "support/bats-assert/load"

setup() {
  TEST_DIR=$(mktemp -d)
  FILE="$TEST_DIR/file"
  source "$BATS_TEST_DIRNAME/../libappend"
}

teardown() {
  rm -rf "$TEST_DIR"
}

# Compares every byte, so missing or extra newlines are detected.
# The expected content is a printf format string.
assert_file_content() {
  printf "$2" > "$TEST_DIR/expected"
  run diff "$TEST_DIR/expected" "$1"
  assert_success
}

@test "ensure_append_on_new_line: starts on a new line and adds a trailing newline when the file has none" {
  printf 'first' > "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  assert_file_content "$FILE" 'first\nsecond\n'
}

@test "ensure_append_on_new_line: adds no blank line and keeps the trailing newline when the file has one" {
  printf 'first\n' > "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  assert_file_content "$FILE" 'first\nsecond\n'
}

@test "ensure_append_on_new_line: keeps blank lines at the end of the file" {
  printf 'first\n\n' > "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  assert_file_content "$FILE" 'first\n\nsecond\n'
}

@test "ensure_append_on_new_line: adds no blank line when the file is empty" {
  : > "$FILE"

  run ensure_append_on_new_line "$FILE" "first"
  assert_success
  assert_file_content "$FILE" 'first\n'
}

@test "ensure_append_on_new_line: creates the file when it does not exist" {
  run ensure_append_on_new_line "$FILE" "first"
  assert_success
  assert_file_content "$FILE" 'first\n'
}

@test "ensure_append_on_new_line: appends content with multiple lines" {
  printf 'Host github.com\n  User git' > "$FILE"

  run ensure_append_on_new_line "$FILE" "Host bitbucket.org
  HostName ssh.bitbucket.org"
  assert_success
  assert_file_content "$FILE" 'Host github.com\n  User git\nHost bitbucket.org\n  HostName ssh.bitbucket.org\n'
}

@test "ensure_append_on_new_line: puts each append on its own line" {
  printf 'first' > "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  run ensure_append_on_new_line "$FILE" "third"
  assert_success
  assert_file_content "$FILE" 'first\nsecond\nthird\n'
}

@test "ensure_append_on_new_line: a later append without the function starts on a new line" {
  printf 'first' > "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  echo "third" >> "$FILE"
  assert_file_content "$FILE" 'first\nsecond\nthird\n'
}

@test "ensure_append_on_new_line: writes special characters literally" {
  printf 'first' > "$FILE"

  run ensure_append_on_new_line "$FILE" '100%s $HOME \n *'
  assert_success
  assert_file_content "$FILE" 'first\n100%%s $HOME \\n *\n'
}

@test "ensure_append_on_new_line: supports paths with spaces" {
  printf 'first' > "$TEST_DIR/file with spaces"

  run ensure_append_on_new_line "$TEST_DIR/file with spaces" "second"
  assert_success
  assert_file_content "$TEST_DIR/file with spaces" 'first\nsecond\n'
}

@test "ensure_append_on_new_line: appends to the target of a symlink and keeps the link" {
  printf 'first' > "$FILE"
  ln -s "$FILE" "$TEST_DIR/link"

  run ensure_append_on_new_line "$TEST_DIR/link" "second"
  assert_success
  assert_file_content "$FILE" 'first\nsecond\n'
  [ -L "$TEST_DIR/link" ]
}

@test "ensure_append_on_new_line: starts on a new line when the file cannot be read" {
  if [ "$(id -u)" -eq 0 ]; then
    skip "root can read any file"
  fi

  printf 'first' > "$FILE"
  chmod 200 "$FILE"

  run ensure_append_on_new_line "$FILE" "second"
  assert_success
  chmod 600 "$FILE"
  assert_file_content "$FILE" 'first\nsecond\n'
}

@test "ensure_append_on_new_line: fails when the directory does not exist" {
  run ensure_append_on_new_line "$TEST_DIR/missing/file" "first"
  assert_failure 1
  [ ! -e "$TEST_DIR/missing" ]
}
