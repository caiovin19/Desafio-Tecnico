# Pergunta 3 — E-mail e deliverability (Exim)

## Cenário
Cliente relata que e-mails enviados pelo site dele caem em spam ou não chegam.

## Onde verificar os logs de entrega no Exim e o que procurar

No Debian/Ubuntu, o Exim registra em `/var/log/exim4/mainlog` (e `rejectlog`,
`paniclog` na mesma pasta). Eu procuraria:

```bash
sudo tail -n 200 -f /var/log/exim4/mainlog
sudo exim -bp                     # fila de e-mails presos (queue)
sudo exiqgrep -i                  # IDs na fila
sudo exim -Mvl <message-id>       # log detalhado de uma mensagem específica
```

No `mainlog`, cada linha de entrega tem um código de status:
- `=>` entrega concluída com sucesso;
- `**` falha permanente (bounce) — geralmente vem com o motivo, ex.:
  `550 5.7.1 Message rejected due to SPF/DKIM failure` ou blacklist;
- `==` falha temporária, será retentado (ex.: timeout, greylisting do destino);
- `Completed` no fim indica que o Exim terminou de processar a mensagem.

Eu buscaria pelo domínio do destinatário ou pelo `message-id` do e-mail que o cliente
reportou, e leria a mensagem de erro devolvida pelo servidor de destino — normalmente
ela já diz o motivo (SPF, DKIM, reputação de IP, rate limit, etc.).

## Como verificar se o IP está em blacklist e como comunicar ao cliente

**Verificação técnica:**
```bash
# manual, contra uma RBL especifica (Spamhaus, por ex.)
dig +short $(echo $IP | awk -F. '{print $4"."$3"."$2"."$1}').zen.spamhaus.org

# ou via uma ferramenta consolidada
# https://mxtoolbox.com/blacklists.aspx (informar o IP público do servidor de envio)
```
Eu checaria o IP nas RBLs mais relevantes (Spamhaus, Barracuda, SORBS, SpamCop) e, se
listado, seguiria o processo de delisting do provedor específico (cada um tem seu
próprio formulário/procedimento).

**Como eu explicaria ao cliente (não técnico):**

> "Seu e-mail está sendo enviado corretamente pelo nosso servidor, mas o provedor que
> recebe (Gmail, Outlook, etc.) está desconfiando dele — isso pode acontecer por três
> motivos: (1) falta uma 'autorização' no seu domínio dizendo que nosso servidor pode
> enviar e-mail em seu nome [SPF/DKIM], (2) o servidor que enviou está numa lista de
> bloqueio por ter enviado spam no passado [blacklist], ou (3) o conteúdo do e-mail
> parece spam para os filtros automáticos. Estou verificando qual desses é o caso e
> vou aplicar a correção — pode levar algumas horas até os provedores atualizarem."

## Entrega de código

[`check_email_deliverability.sh`](./check_email_deliverability.sh) — recebe um domínio
como argumento (e opcionalmente um seletor DKIM) e gera um relatório verificando:
- **SPF**: existência, se há mais de um registro (inválido por RFC), e se a política é
  permissiva (`~all`/`?all`) ou restritiva (`-all`);
- **DKIM**: tenta seletores comuns (`default`, `google`, `selector1`, `selector2`,
  `mail`, `k1`, `dkim`, `s1`) já que o seletor não tem localização fixa — se não
  informado nem encontrado, o script explica que o seletor real deve ser obtido do
  cabeçalho `DKIM-Signature` de um e-mail real ou da config do Exim;
- **DMARC**: existência, política (`none`/`quarantine`/`reject`) e se há endereço de
  relatório (`rua=`) configurado;
- **PTR/rDNS**: resolve o MX (ou A, se não houver MX) do domínio, pega o IP, faz a
  consulta reversa e valida *forward-confirmed rDNS* (o PTR resolve de volta pro
  mesmo IP).

### Como rodar / validar
```bash
chmod +x check_email_deliverability.sh
./check_email_deliverability.sh gmail.com
./check_email_deliverability.sh meudominio.com.br default   # com seletor DKIM conhecido
```

### Premissas assumidas
- Assumi ambiente Debian/Ubuntu para os caminhos de log do Exim.
- Como DKIM não tem descoberta automática via DNS, o script "chuta" seletores comuns;
  deixei isso explícito no output para não passar falsa sensação de certeza quando o
  seletor real for outro.

### O que faria diferente em produção
- Adicionaria parsing de relatórios DMARC agregados (XML enviados para o `rua=`) para
  identificar automaticamente fontes de spoofing.
- Integraria com uma API de reputação (ex.: Spamhaus, ou um serviço pago tipo
  `mxtoolbox`) em vez de consultar RBLs individualmente via `dig`, para cobertura mais
  ampla de listas.
