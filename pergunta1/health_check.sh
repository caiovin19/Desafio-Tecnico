#!/usr/bin/env bash
#
# health_check.sh
# Verifica se Nginx e PHP-FPM estao ativos e respondendo.
# Feito para rodar via cron. Registra em log e, se configurado,
# dispara um alerta (webhook) quando algum servico esta fora do ar.
#
# Uso:
#   ./health_check.sh
#
# Configuracao via variaveis de ambiente (opcional):
#   HEALTHCHECK_URL   - URL local a testar (default: http://127.0.0.1/)
#   PHP_FPM_SERVICE    - nome do servico systemd do PHP-FPM (default: autodetectado)
#   ALERT_WEBHOOK_URL  - se definido, envia POST (ex.: Slack/Discord incoming webhook) quando algo falha
#   LOG_FILE           - caminho do log (default: /var/log/health_check.log)
#
# Exemplo de crontab (a cada 5 minutos):
#   */5 * * * * /usr/local/bin/health_check.sh >/dev/null 2>&1

set -uo pipefail
# Nao uso "set -e" de proposito: o script precisa continuar checando os
# demais servicos mesmo se uma checagem individual falhar, e decidir o
# exit code no final.

LOG_FILE="${LOG_FILE:-/var/log/health_check.log}"
HEALTHCHECK_URL="${HEALTHCHECK_URL:-http://127.0.0.1/}"
ALERT_WEBHOOK_URL="${ALERT_WEBHOOK_URL:-}"
LOCK_FILE="/tmp/health_check.sh.lock"
NGINX_SERVICE="nginx"

# --- lock para evitar execucoes sobrepostas via cron ---
exec 200>"$LOCK_FILE"
if ! flock -n 200; then
    echo "$(date '+%F %T') [WARN] Execucao anterior ainda em andamento, abortando." >> "$LOG_FILE"
    exit 0
fi

log() {
    local level="$1"; shift
    echo "$(date '+%F %T') [$level] $*" | tee -a "$LOG_FILE"
}

alert() {
    local message="$1"
    if [[ -n "$ALERT_WEBHOOK_URL" ]]; then
        curl -fsS -X POST -H 'Content-Type: application/json' \
            -d "{\"text\": \"[health_check] $(hostname): ${message}\"}" \
            "$ALERT_WEBHOOK_URL" >/dev/null 2>&1 \
            || log "WARN" "Falha ao enviar alerta para o webhook"
    fi
}

FAILED=0

# --- detecta o nome do servico php-fpm (varia entre distros/versoes) ---
detect_php_fpm_service() {
    if [[ -n "${PHP_FPM_SERVICE:-}" ]]; then
        echo "$PHP_FPM_SERVICE"
        return
    fi
    systemctl list-units --type=service --all 2>/dev/null \
        | awk '{print $1}' \
        | grep -E '^php[0-9.]*-fpm\.service$' \
        | head -n1 \
        | sed 's/\.service$//'
}

PHP_FPM_SERVICE_NAME="$(detect_php_fpm_service)"

# --- checagem 1: nginx ativo (systemd) ---
if systemctl is-active --quiet "$NGINX_SERVICE"; then
    log "INFO" "Nginx: ativo"
else
    log "ERROR" "Nginx: servico $NGINX_SERVICE nao esta ativo"
    alert "Nginx esta fora do ar (systemctl is-active falhou)"
    FAILED=1
fi

# --- checagem 2: php-fpm ativo (systemd) ---
if [[ -z "$PHP_FPM_SERVICE_NAME" ]]; then
    log "ERROR" "PHP-FPM: nenhum servico php*-fpm encontrado no systemd"
    alert "Nenhum servico PHP-FPM encontrado no host"
    FAILED=1
elif systemctl is-active --quiet "$PHP_FPM_SERVICE_NAME"; then
    log "INFO" "PHP-FPM: ativo ($PHP_FPM_SERVICE_NAME)"
else
    log "ERROR" "PHP-FPM: servico $PHP_FPM_SERVICE_NAME nao esta ativo"
    alert "PHP-FPM ($PHP_FPM_SERVICE_NAME) esta fora do ar"
    FAILED=1
fi

# --- checagem 3: nginx respondendo a requisicoes HTTP ---
HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$HEALTHCHECK_URL" || echo "000")"
if [[ "$HTTP_CODE" =~ ^(2|3)[0-9]{2}$ ]]; then
    log "INFO" "HTTP check ($HEALTHCHECK_URL): OK ($HTTP_CODE)"
elif [[ "$HTTP_CODE" == "502" || "$HTTP_CODE" == "504" ]]; then
    log "ERROR" "HTTP check ($HEALTHCHECK_URL): $HTTP_CODE - Nginx no ar mas upstream (PHP-FPM) provavelmente fora"
    alert "HTTP $HTTP_CODE em $HEALTHCHECK_URL - possivel falha no PHP-FPM/upstream"
    FAILED=1
else
    log "ERROR" "HTTP check ($HEALTHCHECK_URL): resposta inesperada ($HTTP_CODE)"
    alert "HTTP check retornou codigo inesperado ($HTTP_CODE) em $HEALTHCHECK_URL"
    FAILED=1
fi

# --- checagem 4: socket/porta do PHP-FPM realmente aceitando conexoes ---
# Cobre o caso do processo "ativo" no systemd mas socket travado/nao escutando.
FPM_SOCKET="$(find /run/php /var/run/php -maxdepth 1 -name '*.sock' 2>/dev/null | head -n1)"
if [[ -n "$FPM_SOCKET" ]]; then
    if [[ -S "$FPM_SOCKET" ]]; then
        log "INFO" "PHP-FPM socket: $FPM_SOCKET presente"
    else
        log "ERROR" "PHP-FPM socket: $FPM_SOCKET nao encontrado como socket valido"
        alert "Socket do PHP-FPM ($FPM_SOCKET) invalido ou ausente"
        FAILED=1
    fi
fi

if [[ "$FAILED" -eq 0 ]]; then
    log "INFO" "health_check: todos os servicos OK"
    exit 0
else
    log "ERROR" "health_check: um ou mais servicos com problema"
    exit 1
fi
