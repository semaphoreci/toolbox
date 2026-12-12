setup() {
  source "$BATS_TEST_DIRNAME/../libchecksum"
  workdir="$(mktemp -d)"
  cd "$workdir"
}

teardown() {
  rm -rf "$workdir"
}

@test "checksum handles literal file names" {
  for path in "project lock.txt" "a[1].txt" "-file" "key=value"; do
    printf 'abc' > "$path"
    run checksum "$path"
    [ "$status" -eq 0 ]
    [ "$output" = "900150983cd24fb0d6963f7d28e17f72" ]
  done
}

@test "checksum reads standard input" {
  run bash -c 'printf abc | checksum'
  [ "$status" -eq 0 ]
  [ "$output" = "900150983cd24fb0d6963f7d28e17f72" ]

  run bash -c 'printf abc | checksum -'
  [ "$status" -eq 0 ]
  [ "$output" = "900150983cd24fb0d6963f7d28e17f72" ]
}

@test "checksum fails if the input file does not exist" {
  run checksum missing
  [ "$status" -ne 0 ]
}
