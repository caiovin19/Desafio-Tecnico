#!/usr/bin/env bash
#
# check_email_deliverability.sh
#
# Dado um dominio, verifica SPF, DKIM, DMARC e PTR/rDNS e imprime um
# relatorio indicando o que esta presente/ausente/possivelmente mal
# configurado. Usa `dig` (pacote dnsutils/bind-utils).
#
# Uso:
#   ./check_email_deliverability.sh dominio.com [seletor-dkim]
#
# Se o seletor DKIM nao for informado, o script tenta alguns seletores
# comuns (default, google, selector1, selector2, mail, k1). DKIM nao tem
# um local fixo (fica em "<seletor>._domainkey.dominio.com"), entao sem
# saber o seletor certo so da pra "chutar" os mais usuais - isso e
# explicado no relatorio.

set -uo pipefail

DOMAIN="${1:-}"
DKIM_SELECTOR="${2:-}"

if [[ -z "$DOMAIN" ]]; then
    echo "Uso: $0 <dominio> [seletor-dkim]" >&2
    exit 1
fi

if ! command -v dig >/dev/null 2>&1; then
    echo "Erro: 'dig' nao encontrado. Instale com: sudo apt install dnsutils" >&2
    exit 1
fi

OK="[OK]"
FAIL="[AUSENTE]"
WARN="[ATENCAO]"

echo "=================================================================="
echo " Relatorio de deliverability para: $DOMAIN"
echo " Gerado em: $(date '+%F %T')"
echo "=================================================================="

# ---------------------------------------------------------------------
# SPF
# ---------------------------------------------------------------------
echo
echo "--- SPF (Sender Policy Framework) ---"
SPF_RECORD="$(dig +short TXT "$DOMAIN" | grep -i 'v=spf1' | tr -d '"')"

if [[ -z "$SPF_RECORD" ]]; then
    echo "$FAIL Nenhum registro SPF encontrado em TXT $DOMAIN."
    echo "     Sem SPF, servidores recebedores nao tem como validar quais IPs"
    echo "     tem permissao de enviar e-mail em nome deste dominio."
else
    echo "$OK Registro encontrado:"
    echo "     $SPF_RECORD"
    if echo "$SPF_RECORD" | grep -q -- '-all'; then
        echo "     Politica: -all (hard fail; rejeita remetentes nao autorizados) — ideal."
    elif echo "$SPF_RECORD" | grep -q -- '~all'; then
        echo "$WARN Politica: ~all (soft fail; e-mails nao autorizados sao marcados,"
        echo "     mas nao necessariamente rejeitados). Considere migrar para -all"
        echo "     apos validar que todos os remetentes legitimos estao cobertos."
    elif echo "$SPF_RECORD" | grep -q -- '?all\|+all'; then
        echo "$WARN Politica permissiva (?all ou +all) — praticamente nao protege"
        echo "     contra spoofing. Revisar."
    fi
    # SPF so pode ter 1 registro TXT v=spf1 por dominio
    SPF_COUNT="$(dig +short TXT "$DOMAIN" | grep -ic 'v=spf1')"
    if [[ "$SPF_COUNT" -gt 1 ]]; then
        echo "$WARN Mais de um registro SPF encontrado ($SPF_COUNT). RFC 7208 exige"
        echo "     apenas um — multiplos registros invalidam o SPF do dominio."
    fi
fi

# ---------------------------------------------------------------------
# DKIM
# ---------------------------------------------------------------------
echo
echo "--- DKIM (DomainKeys Identified Mail) ---"
DKIM_FOUND=0
SELECTORS_TO_TRY=()
if [[ -n "$DKIM_SELECTOR" ]]; then
    SELECTORS_TO_TRY=("$DKIM_SELECTOR")
else
    SELECTORS_TO_TRY=(default google selector1 selector2 mail k1 dkim s1)
    echo "     (nenhum seletor informado; tentando seletores comuns: ${SELECTORS_TO_TRY[*]})"
fi

for sel in "${SELECTORS_TO_TRY[@]}"; do
    DKIM_RECORD="$(dig +short TXT "${sel}._domainkey.${DOMAIN}" | tr -d '"')"
    if [[ -n "$DKIM_RECORD" ]]; then
        echo "$OK Seletor '$sel' encontrado em ${sel}._domainkey.${DOMAIN}:"
        echo "     ${DKIM_RECORD:0:100}..."
        DKIM_FOUND=1
    fi
done

if [[ "$DKIM_FOUND" -eq 0 ]]; then
    echo "$FAIL Nenhum seletor DKIM comum encontrado."
    echo "     DKIM nao tem local fixo — o seletor real e definido em quem envia"
    echo "     o e-mail (Exim, Google Workspace, etc.). O jeito confiavel de achar"
    echo "     e olhar o cabecalho 'DKIM-Signature: ... s=<seletor>' de um e-mail"
    echo "     enviado por este dominio, ou checar a config do Exim"
    echo "     (geralmente em /etc/exim4/dkim ou na config de dkim_selector)."
fi

# ---------------------------------------------------------------------
# DMARC
# ---------------------------------------------------------------------
echo
echo "--- DMARC ---"
DMARC_RECORD="$(dig +short TXT "_dmarc.${DOMAIN}" | grep -i 'v=DMARC1' | tr -d '"')"

if [[ -z "$DMARC_RECORD" ]]; then
    echo "$FAIL Nenhum registro DMARC encontrado em _dmarc.${DOMAIN}."
    echo "     Sem DMARC, o dominio nao informa aos recebedores o que fazer com"
    echo "     e-mails que falham SPF/DKIM, e o dono do dominio nao recebe"
    echo "     relatorios de tentativas de spoofing."
else
    echo "$OK Registro encontrado:"
    echo "     $DMARC_RECORD"
    POLICY="$(echo "$DMARC_RECORD" | grep -oE 'p=[a-z]+' | cut -d= -f2)"
    case "$POLICY" in
        none)
            echo "$WARN Politica p=none: apenas monitora, nao bloqueia nem envia pra"
            echo "     spam. Bom para comecar, mas nao protege contra spoofing sozinho."
            ;;
        quarantine)
            echo "     Politica p=quarantine: e-mails que falham vao para spam/quarentena."
            ;;
        reject)
            echo "     Politica p=reject: e-mails que falham sao rejeitados — mais rigido."
            ;;
        *)
            echo "$WARN Nao foi possivel identificar a tag 'p=' (politica) no registro."
            ;;
    esac
    if ! echo "$DMARC_RECORD" | grep -q 'rua='; then
        echo "$WARN Sem tag 'rua=' (endereco para relatorios agregados) — voce nao"
        echo "     recebera visibilidade de quem esta enviando e-mail 'em nome' do"
        echo "     seu dominio."
    fi
fi

# ---------------------------------------------------------------------
# PTR / rDNS
# ---------------------------------------------------------------------
echo
echo "--- PTR / rDNS (reverse DNS) ---"
MX_HOST="$(dig +short MX "$DOMAIN" | sort -n | head -n1 | awk '{print $2}' | sed 's/\.$//')"

if [[ -z "$MX_HOST" ]]; then
    echo "$WARN Nenhum registro MX encontrado para $DOMAIN — assumindo que o proprio"
    echo "     dominio/A record e usado para envio. Resolvendo A de $DOMAIN."
    TARGET_HOST="$DOMAIN"
else
    echo "     MX de menor prioridade: $MX_HOST"
    TARGET_HOST="$MX_HOST"
fi

IP="$(dig +short A "$TARGET_HOST" | head -n1)"

if [[ -z "$IP" ]]; then
    echo "$FAIL Nao foi possivel resolver um IP (A record) para $TARGET_HOST."
else
    echo "     IP do servidor de envio: $IP"
    PTR="$(dig +short -x "$IP" | sed 's/\.$//')"
    if [[ -z "$PTR" ]]; then
        echo "$FAIL Nenhum PTR configurado para $IP."
        echo "     Muitos provedores (Gmail, Outlook) rejeitam ou marcam como spam"
        echo "     e-mails vindos de IPs sem rDNS. O PTR normalmente e configurado"
        echo "     junto ao provedor de IP/datacenter, nao no DNS do dominio."
    else
        echo "$OK PTR encontrado: $IP -> $PTR"
        # rDNS "saudavel" costuma bater (forward-confirmed) com o hostname de envio
        FORWARD_CHECK="$(dig +short A "$PTR" | head -n1)"
        if [[ "$FORWARD_CHECK" == "$IP" ]]; then
            echo "     Forward-confirmed rDNS (FCrDNS) OK: $PTR resolve de volta para $IP."
        else
            echo "$WARN PTR nao bate com o forward DNS de $PTR (FCrDNS falhou)."
            echo "     Alguns filtros anti-spam sao mais rigorosos com isso."
        fi
    fi
fi

echo
echo "=================================================================="
echo " Fim do relatorio."
echo "=================================================================="
