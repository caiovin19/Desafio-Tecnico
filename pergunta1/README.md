# Pergunta 1 — Linux e resolução de problemas

## Cenário
Servidor de hospedagem retornando **502** para os sites de um cliente. Nginx está no ar,
páginas não carregam, sem histórico de mudanças recentes.

## Diagnóstico — comandos que eu usaria

**1. Confirmar o sintoma e isolar a camada**
```bash
curl -I http://localhost/           # do próprio servidor, sem DNS/CDN no meio
curl -I http://<dominio-do-cliente> # de fora, para ver se é algo de rede/DNS/proxy externo
```

**2. Status dos serviços**
```bash
systemctl status nginx
systemctl status php8.1-fpm   # nome varia por versão/distro: php-fpm, php7.4-fpm, etc.
systemctl list-units --type=service | grep -i fpm
```

**3. Logs**
```bash
tail -n 100 -f /var/log/nginx/error.log
tail -n 100 -f /var/log/nginx/<site>-error.log   # se houver log por vhost
journalctl -u php8.1-fpm -n 100 --no-pager
tail -n 100 /var/log/php8.1-fpm.log
```
No error.log do Nginx, um 502 quase sempre aparece como algo do tipo
`upstream sent too big header`, `connect() failed (111: Connection refused)` ou
`recv() failed (104: Connection reset by peer) while reading response header from upstream`.
A mensagem exata já direciona a causa.

**4. Portas e sockets**
```bash
ss -tlnp | grep -E '80|443|9000'      # nginx e fpm escutando?
ls -la /run/php/                       # socket unix do fpm existe? dono/permissão corretos?
```

**5. Processos e recursos**
```bash
ps aux | grep -E 'nginx|php-fpm'
top -bn1 | head -20
free -h
df -h                                  # disco cheio derruba o fpm silenciosamente
```

**6. Teste direto no upstream** (contorna o Nginx para saber se o problema é ele ou o PHP-FPM)
```bash
# se o fpm escuta em socket TCP:
cgi-fcgi -bind -connect 127.0.0.1:9000
# ou, mais prático, um teste com um phpinfo isolado direto por outra porta/socket
```

## 3 causas prováveis de 502 (Nginx + PHP-FPM) e como confirmar cada uma

1. **PHP-FPM caído ou reiniciando (crash loop)**
   - Confirmação: `systemctl status php-fpm` mostra `failed`/`inactive`; `journalctl -u php-fpm`
     mostra crash, `Out of memory` do OOM killer (`dmesg | grep -i oom`), ou erro de sintaxe
     num arquivo `.ini`/pool após uma mudança recente.

2. **Pool do PHP-FPM esgotado (`pm.max_children` atingido) ou timeout**
   - Confirmação: no log do fpm aparece `server reached pm.max_children children, consider
     raising it` ou `execution timed out`; no Nginx aparece `upstream timed out (110:
     Connection timed out)`. Confirma-se olhando `ps aux | grep php-fpm | wc -l` no momento
     do erro e comparando com o limite configurado.

3. **Socket/porta errada ou permissão incorreta entre Nginx e PHP-FPM**
   - Ex.: Nginx aponta para `unix:/run/php/php8.1-fpm.sock` mas o pool foi alterado para
     escutar em `127.0.0.1:9000` (ou vice-versa), ou o socket existe mas o usuário do Nginx
     (`www-data`) não tem permissão de leitura/escrita nele.
   - Confirmação: `nginx -T | grep fastcgi_pass` comparado com `listen =` no pool
     (`/etc/php/8.1/fpm/pool.d/www.conf`), e `ls -la` no socket para conferir dono/grupo/modo.

Outras causas comuns que também vale citar: disco cheio (fpm não consegue escrever
sessão/log e trava), `open_basedir`/permissão de diretório bloqueando o worker, ou um
deploy que sobrescreveu o pool `.conf` com uma configuração inválida.

## Como diferenciar servidor web x aplicação x rede

- **Servidor web (Nginx) com problema**: `curl -I http://localhost/` já falha ou nem
  conecta na porta 80/443 localmente; `nginx -t` acusa erro de config; `systemctl status
  nginx` mostra falha.
- **Aplicação (PHP-FPM/WordPress) com problema**: Nginx responde e está com status
  `active (running)`, mas o **upstream** (PHP-FPM) está caído, travado ou lento — o erro
  502/504 aparece especificamente no log do Nginx referenciando `upstream`. Testar direto
  no socket do FPM (contornando o Nginx) confirma se o problema é essa camada.
  Erros de aplicação em si (bug no código, plugin do WordPress) normalmente geram 500,
  não 502 — o 502 é tipicamente "o Nginx não conseguiu falar com o worker", não "o worker
  respondeu com erro".
- **Rede**: local funciona (`curl -I http://localhost/` OK) mas de fora não; nesse caso
  reviso firewall (`iptables`/`ufw`/security group), DNS (`dig <dominio>`), proxy/CDN na
  frente (Cloudflare, etc.) e se a porta está de fato aberta externamente
  (`nc -zv <ip> 443` de outra máquina).

## Entrega de código

[`health_check.sh`](./health_check.sh) — verifica:
- se os serviços `nginx` e `php*-fpm` estão ativos via `systemctl is-active`;
- se o Nginx responde com um código HTTP válido numa URL local (detecta especificamente
  502/504, que indicam falha do upstream);
- se o socket do PHP-FPM existe e é um socket válido.

Registra tudo em log com timestamp, usa `flock` para não sobrepor execuções via cron, e
opcionalmente dispara um alerta via webhook (`ALERT_WEBHOOK_URL`) se algo estiver fora do
ar. Não usa `set -e` de propósito — o objetivo é continuar checando todos os itens mesmo
que um falhe, e decidir o exit code no final (0 = tudo ok, 1 = algo falhou), para poder ser
usado tanto em cron quanto como probe de monitoramento externo.

### Como rodar / validar
```bash
chmod +x health_check.sh
sudo ./health_check.sh
cat /var/log/health_check.log

# simulando falha (para validar o alerta/log):
sudo systemctl stop php8.1-fpm
sudo ./health_check.sh; echo "exit code: $?"
sudo systemctl start php8.1-fpm
```

Para rodar via cron a cada 5 minutos:
```cron
*/5 * * * * /usr/local/bin/health_check.sh >/dev/null 2>&1
```

### O que faria diferente em produção
- Integraria com um sistema de monitoramento de verdade (Zabbix/Prometheus node
  exporter + Alertmanager) em vez de um webhook simples — mais histórico, thresholds e
  agrupamento de alertas.
- Adicionaria retry/backoff antes de alertar, para não disparar alarme falso em picos
  momentâneos de 1-2 segundos.
- Rodaria como um serviço `systemd` com `Type=oneshot` + timer, em vez de cron puro,
  para ter logs centralizados no `journalctl` e melhor controle de execuções sobrepostas.
