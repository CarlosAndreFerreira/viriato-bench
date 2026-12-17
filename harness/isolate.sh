#!/usr/bin/env bash
# Isola o agente do que o pontua. Carregado (source) pelo bench.sh; precisa de $ROOT.
#
# Porque: ate 2026-12-17 o agente corria com cwd dentro do repo e com Bash, por
# isso tinha tasks/*/verify.py, tasks/*/score.sh, verify/reference_* e as runs e
# logs anteriores a dois ou tres diretorios de distancia. Em pelo menos duas
# runs da grelha nuclear o Claude correu o verificador oficial antes de entregar
# (RESULTS.md 6.8). O prompt nao o proibe, e pedir nao e controlo.
#
# Como: bubblewrap com o sistema inteiro como esta (--dev-bind / /: mesmas
# ferramentas, mesmo HOME, mesma rede), menos o repo, que fica vazio (--tmpfs).
# De volta ficam so a pasta da run, harness/ (config dos agentes) e o que o
# harness precisar e pedir pelo nome. Nao e uma sandbox de seguranca: esconde o
# criterio, nao limita o agente.
#
#   ISOLATE=auto  (omissao) usa o bwrap se existir e funcionar; senao avisa e corre sem
#   ISOLATE=bwrap exige-o: sem bwrap o bench nao arranca
#   ISOLATE=off   corre como antes de 2026-12-17 (para reproduzir batches antigos)

# Onde o `make check-reference` deixa copias das solucoes de referencia.
ISO_REF_TMP="${ISO_REF_TMP:-/tmp/lb-ref}"

iso_works() {
  command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / --tmpfs "$ROOT" true >/dev/null 2>&1
}

# Decide o modo uma vez por batch. Escreve em ISOLATION: "bwrap" ou "off".
iso_init() {
  case "${ISOLATE:-auto}" in
    off)   ISOLATION=off ;;
    bwrap) iso_works || { echo "ISOLATE=bwrap mas o bwrap nao funciona aqui (instala bubblewrap; no Ubuntu 24.04: sysctl kernel.apparmor_restrict_unprivileged_userns=0)" >&2; return 1; }
           ISOLATION=bwrap ;;
    auto)  if iso_works; then ISOLATION=bwrap; else ISOLATION=off; fi ;;
    *)     echo "ISOLATE desconhecido: ${ISOLATE} (auto|bwrap|off)" >&2; return 1 ;;
  esac
}

# Preenche o array ISO com o prefixo a por antes do comando do agente.
# cwd tem de ser a pasta da run. $@ = caminhos dentro do repo que este harness
# precisa de ler ou escrever (config gerada por run, pasta de sessao).
iso_setup() {
  ISO=()
  [[ "${ISOLATION:-off}" == bwrap ]] || return 0
  ISO=(bwrap --dev-bind / / --tmpfs "$ROOT" --bind "$PWD" "$PWD" --bind "$ROOT/harness" "$ROOT/harness")
  [[ -d "$ISO_REF_TMP" ]] && ISO+=(--tmpfs "$ISO_REF_TMP")
  local p
  for p in "$@"; do
    [[ -e "$p" ]] && ISO+=(--bind "$p" "$p")
  done
  ISO+=(--chdir "$PWD" --)
}

# Rede de seguranca que nao depende do bwrap: procura no que o agente escreveu
# nomes de ficheiros que so existem do lado de quem pontua. Imprime as linhas
# encontradas (vazio = nada). Nos logs publicados ate 2026-09-26 este padrao so
# aparece nas duas runs descritas em RESULTS.md 6.8.
ISO_REF_PATTERN='verify\.py|score\.sh|reference_(v1|v2|maze)|check-reference'
iso_checker_refs() {
  local f
  for f in "$@"; do
    [[ -f "$f" ]] && grep -oE ".{0,80}($ISO_REF_PATTERN).{0,80}" "$f" | head -5
  done
  return 0
}
