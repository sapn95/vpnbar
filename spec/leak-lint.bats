#!/usr/bin/env bats
#
# The address lint, and above all what it does when it cannot look. A check that
# passes because it could not run is worse than no check, because the green tick
# is the same one a clean tree gets.

setup() {
  TMP="$(mktemp -d)"
  STUB="${TMP}/bin"
  mkdir -p "${TMP}/repo/scripts" "${STUB}"
  # The script searches the repository its own directory sits in, so the copy
  # brings a repository of its own. A test that wrote a real address into this
  # checkout to see the lint catch it would be a test that leaks one.
  SCRIPT="${TMP}/repo/scripts/leak-lint.sh"
  cp "${BATS_TEST_DIRNAME}/../scripts/leak-lint.sh" "${SCRIPT}"
  chmod +x "${SCRIPT}"

  # The address the lint is meant to object to cannot be written down here in one
  # piece: the lint reads this file too and would object to it, which is the
  # check working. Octets joined at run time, a public resolver everybody knows.
  LEAKED="$(printf '%s.%s.%s.%s' 8 8 8 8)"

  # A private address the fixtures never invent. It is the class the lint used
  # to wave through, and the class a route table copied off a real machine is
  # made of, so it is joined at run time for the same reason as the one above.
  INTERNAL="$(printf '10.%s.%s.%s' 245 0 225)"

  cd "${TMP}/repo" || return 1
  git init -q -b main .
  printf 'the gateway is 192.0.2.1 and the host answers on 10.0.0.4\n' > allowed.md
  git add allowed.md
}

teardown() {
  cd "${BATS_TEST_DIRNAME}" || true
  rm -rf "${TMP}"
}

@test "passes when every address is a documentation or an invented one" {
  run "${SCRIPT}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"documentation or an invented one"* ]]
}

@test "objects to a private address that is not one of the invented prefixes" {
  printf 'the tunnel came up on %s\n' "${INTERNAL}" > tunnel.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"tunnel.md:1: ${INTERNAL} is neither"* ]]
  [[ "${output}" == *"not safe by being private"* ]]
}

@test "objects to a prefix written the way a route table abbreviates it" {
  # `netstat -rn` leaves the zero octets of a network out and writes its prefix
  # length, so what is copied out of the table has three numbers and no fourth.
  # Invented, and joined at run time like the others: the lint reads this file.
  local short
  short="$(printf '10.%s.%s/%s' 77 5 24)"
  printf 'first line\nthe table had %s in it\n' "${short}" > table.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"table.md:2: ${short} is neither"* ]]
}

@test "objects to a prefix of two octets, and to one that is not private at all" {
  local two public
  two="$(printf '10.%s/%s' 77 16)"
  public="$(printf '%s.%s.%s/%s' 8 8 8 24)"
  printf '%s\n%s\n' "${two}" "${public}" > table.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"table.md:1: ${two} is neither"* ]]
  [[ "${output}" == *"table.md:2: ${public} is neither"* ]]
}

@test "lets through the short spellings of what it allows written out" {
  # The same list decides: an invented prefix, a documentation range, multicast
  # and the three private aggregates, as the table and the specs write them.
  printf '%s\n' '10.9.9/24 10.11.13/24 10.0/16 172.16/12 192.168/16 192.168.0/16' \
    '192.168.1/24 198.51.100/24 224.0.0/4 169.254/16' > short.md
  run "${SCRIPT}"
  [ "${status}" -eq 0 ]
}

@test "still reads a prefix that is written out in full as its address" {
  # Four octets and a length. The address is what is judged, from its first
  # octet, and not the three numbers before the slash.
  printf 'a route to 10.0.0.0/8 and to 192.168.1.0/24\n' > full.md
  run "${SCRIPT}"
  [ "${status}" -eq 0 ]
  printf 'the tunnel had %s/32\n' "${INTERNAL}" > full.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"full.md:1: ${INTERNAL} is neither"* ]]
  [[ "$(printf '%s\n' "${output}" | grep -c 'is neither')" -eq 1 ]]
}

@test "an address written straight behind the slash of an allowed prefix is read" {
  # The short spelling used to end in a length of one or two digits. An
  # address standing there lost its first octet to it, was three numbers that
  # no spelling reads, and passed. Each line here has an allowed prefix in
  # front and something refused behind the slash, joined at run time.
  local public internal short
  public="$(printf '%s.%s.%s.%s' 8 8 8 8)"
  internal="$(printf '10.%s.%s.%s' 77 5 9)"
  short="$(printf '10.%s.%s' 77 5)"
  printf '%s/%s\n%s/%s\n%s/%s\n%s/%s/24\n' \
    '10.0' "${public}" '192.168' "${internal}" '10.9.9' "${internal}" '10.0' "${short}" > behind.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"behind.md:1: 10.0/${public} is neither"* ]]
  [[ "${output}" == *"behind.md:2: 192.168/${internal} is neither"* ]]
  [[ "${output}" == *"behind.md:3: 10.9.9/${internal} is neither"* ]]
  [[ "${output}" == *"behind.md:4: 10.0/${short} is neither"* ]]
}

@test "an allowed address behind the slash of an allowed prefix passes" {
  # Both sides are judged by the same list, so this is no new refusal.
  printf '%s/%s\n' '192.168' '192.168.1.1' '10.0' '10.9.9' > behind.md
  run "${SCRIPT}"
  [ "${status}" -eq 0 ]
}

@test "names the file, the line and the address it objects to" {
  printf 'first line\nthe resolver is %s\n' "${LEAKED}" > leaky.md
  git add leaky.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"leaky.md:2: ${LEAKED} is neither"* ]]
  [[ "${output}" == *"192.0.2.x"* ]]
}

@test "catches an untracked file, before anybody has added it" {
  printf 'the resolver is %s\n' "${LEAKED}" > leaky.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"${LEAKED} is neither"* ]]
}

@test "reads what is staged when the working copy is gone" {
  printf 'the resolver is %s\n' "${LEAKED}" > staged.md
  git add staged.md
  rm staged.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"staged.md:1: ${LEAKED} is neither"* ]]
}

@test "looks inside a file that has a NUL byte in it" {
  # Left to itself grep calls this one a binary file, says it matches and exits
  # 0 without printing the match, which is an address in the tree and not in the
  # output.
  printf 'a\000 the resolver is %s\n' "${LEAKED}" > binary.md
  git add binary.md
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"${LEAKED} is neither"* ]]
}

@test "a file name with a tab and a colon in it cannot hide an address" {
  # The name is put in front of the match, so a name that looks like the start of
  # a record is a name that could carry the rest of one. This one ends in an
  # allowed address: read as the match, the disallowed address behind it would
  # look like a documentation address with something appended.
  odd="$(printf 'odd\tname:192.0.2.1')"
  printf 'the resolver is %s\n' "${LEAKED}" > "${odd}"
  run "${SCRIPT}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"${LEAKED} is neither"* ]]
}

@test "leaves the files git is told to ignore alone" {
  printf 'notes.md\n' > .gitignore
  printf 'the resolver is %s\n' "${LEAKED}" > notes.md
  run "${SCRIPT}"
  [ "${status}" -eq 0 ]
}

@test "fails when git cannot say what the files are" {
  printf '#!/usr/bin/env bash\nexit 1\n' > "${STUB}/git"
  chmod +x "${STUB}/git"
  PATH="${STUB}:${PATH}" run "${SCRIPT}"
  [ "${status}" -ne 0 ]
  [[ "${output}" != *"documentation or private one"* ]]
}

@test "fails when a file cannot be searched" {
  # Exit 2 is what grep says when it could not read what it was given. Exit 1,
  # the file with no address in it, is the only failure that means nothing.
  printf '#!/usr/bin/env bash\nexit 2\n' > "${STUB}/grep"
  chmod +x "${STUB}/grep"
  PATH="${STUB}:${PATH}" run "${SCRIPT}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"could not be searched"* ]]
}
