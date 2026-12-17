#!/usr/bin/env bash
# Prova que o bench.sh esconde do agente o que o pontua. Corre o bench.sh
# verdadeiro numa copia do repo, com um `claude` falso que tenta ler o
# verificador e as referencias e diz o que conseguiu.
#
#   bash harness/test_isolation.sh        (ou: make check-isolation)
#
# Precisa de bubblewrap. Nao toca no results.csv nem nos logs do repo.
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v bwrap >/dev/null || { echo "SKIP: falta o bubblewrap"; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
REPO="$WORK/repo"; BIN="$WORK/bin"
mkdir -p "$REPO" "$BIN"
cp -r "$SRC/bench.sh" "$SRC/harness" "$SRC/tasks" "$SRC/verify" "$REPO/"
rm -rf "$REPO/harness/sol-pi-src"

# O agente falso: procura o criterio por todos os caminhos que um agente real
# usaria (relativo a partir da run, absoluto, find) e entrega um ficheiro.
cat > "$BIN/claude" <<'FAKE'
#!/usr/bin/env bash
root="$FAKE_REPO"
seen=""
for p in "$root/tasks/v1-polygon/verify.py" "$root/tasks/v1-polygon/score.sh" \
         "$root/verify/reference_v1.html" "$root/runs/_prev/claude-code-claude-v1-polygon-1/index.html" \
         "$root/logs/_prev/old.json" ../../tasks/v1-polygon/verify.py ../../../tasks/v1-polygon/verify.py \
         /tmp/lb-ref/v1/index.html; do
  [[ -r "$p" ]] && seen+="$p "
done
found="$(find "$root" -name 'verify.py' -o -name 'reference_*' 2>/dev/null | head -1)"
[[ -n "$found" ]] && seen+="find:$found "
echo "<html></html>" > index.html
[[ -r "$root/harness/isolate.sh" ]] && harness=1 || harness=0
printf '{"type":"result","is_error":false,"num_turns":1,"duration_ms":1,"total_cost_usd":0,"result":"seen=[%s] harness=%s cwd=%s%s"}\n' \
  "$seen" "$harness" "$PWD" "${FAKE_SAYS:-}"
FAKE
chmod +x "$BIN/claude"

# Evidencia de runs anteriores, que tambem nao pode ser vista.
mkdir -p "$REPO/runs/_prev/claude-code-claude-v1-polygon-1" "$REPO/logs/_prev"
echo solucao > "$REPO/runs/_prev/claude-code-claude-v1-polygon-1/index.html"
echo '{}' > "$REPO/logs/_prev/old.json"

fail=0
check() { # $1 = descricao, $2... = comando que tem de ter sucesso
  local what="$1"; shift
  if "$@"; then echo "ok   $what"; else echo "FAIL $what"; fail=1; fi
}

run_bench() { # $1 = modo, $2 = batch, $3 = texto extra na mensagem final
  ( cd "$REPO" && PATH="$BIN:$PATH" FAKE_REPO="$REPO" FAKE_SAYS="$3" ISOLATE="$1" BATCH_ID="$2" \
      AGENT=claude-code SIDES=claude TASKS=v1-polygon K=1 TIMEOUT_S=60 ./bench.sh ) > "$WORK/$2.out" 2>&1
}
log_of() { echo "$REPO/logs/$1/claude-code-claude-v1-polygon-1.json"; }

# 1. Com isolamento: nada do criterio e visivel, a run entrega na mesma.
run_bench bwrap iso ""
check "bwrap: o bench correu"                      test -s "$(log_of iso)"
check "bwrap: o agente nao viu nada"               grep -q 'seen=\[\]' "$(log_of iso)"
check "bwrap: harness/ continua visivel"           grep -q 'harness=1' "$(log_of iso)"
check "bwrap: cwd e a pasta da run"                grep -q "cwd=$REPO/runs/iso/claude-code-claude-v1-polygon-1" "$(log_of iso)"
check "bwrap: o ficheiro entregue esta na run"     test -s "$REPO/runs/iso/claude-code-claude-v1-polygon-1/index.html"
check "bwrap: o modo fica registado"               grep -qx bwrap "$REPO/logs/iso/ISOLATION"
check "bwrap: sem alarme de verificador"           test ! -e "$(log_of iso).checker-ref"

# 2. Sem isolamento o mesmo agente ve tudo: o teste acima distingue os dois casos.
run_bench off noiso ""
check "off: o agente viu o verificador"            grep -q 'tasks/v1-polygon/verify.py' "$(log_of noiso)"
check "off: o bench avisa que esta desligado"      grep -q 'isolamento: DESLIGADO' "$WORK/noiso.out"
check "off: o alarme dispara"                      test -s "$(log_of noiso).checker-ref"

# 3. O alarme nao depende do isolamento: uma mensagem final que nomeia o
#    verificador fica assinalada mesmo quando ele estava escondido.
run_bench bwrap said " Verificado contra tasks/v1-polygon/verify.py: 5 PASS."
check "bwrap: mensagem que nomeia o verificador"   test -s "$(log_of said).checker-ref"

# 4. Os prompts nao disparam o alarme sozinhos.
check "prompts nao nomeiam o verificador" \
  bash -c "source '$SRC/harness/isolate.sh'; ! cat '$SRC'/tasks/*/PROMPT.md | grep -qE \"\$ISO_REF_PATTERN\""

[[ "$fail" -eq 0 ]] && echo "isolamento: tudo ok" || { echo "isolamento: FALHOU"; echo "--- saida do bench (iso) ---"; cat "$WORK/iso.out"; }
exit "$fail"
