# Pergunta 2 — Nginx + LiteSpeed para WordPress

## Relação entre Nginx e LiteSpeed/LSPHP

Nesse desenho, o **Nginx fica na borda**: é ele quem recebe a conexão HTTP/HTTPS do
visitante, termina TLS, decide qual vhost/domínio atende, serve arquivos estáticos
diretamente (imagens, CSS, JS) e aplica regras de performance (gzip, cache, expires).

Quando a requisição precisa ser processada por PHP (praticamente tudo no WordPress,
via `index.php`), o Nginx **não executa PHP** — ele repassa a requisição por FastCGI
para o **LSPHP** (o interpretador PHP do LiteSpeed), que roda como worker separado,
igual em espírito ao PHP-FPM. O LSPHP executa o código do WordPress, fala com o MySQL,
monta o HTML, e devolve a resposta pro Nginx, que entrega ao visitante.

Resumindo a divisão de trabalho:
- **Nginx**: borda/proxy, TLS, roteamento por domínio, estáticos, cache de página, gzip.
- **LiteSpeed/LSPHP**: execução do PHP/WordPress propriamente dito (o "worker" da
  aplicação).

## Para que serve o LSCache / cache de página

O WordPress monta cada página dinamicamente a cada requisição: consulta o banco,
processa plugins e o tema, e gera o HTML na hora. Isso é caro em CPU e cada visita
repete o mesmo trabalho para o mesmo conteúdo. O **LSCache** (ou um cache de página
equivalente, como `fastcgi_cache` no Nginx) guarda o HTML **já pronto** da primeira
requisição e serve esse HTML nas próximas, sem passar pelo PHP nem pelo banco —
isso reduz drasticamente o tempo de resposta e a carga no servidor, especialmente em
picos de tráfego.

**Exemplo de conteúdo que não deve ser cacheado**: a área logada do `/wp-admin/`, a
tela de login (`wp-login.php`) e, de forma geral, qualquer resposta para um usuário
autenticado (ex.: página com "Olá, Fulano" ou carrinho de compras no WooCommerce).
Se isso for cacheado, o **próximo visitante pode ver o HTML gerado para outra pessoa**
— um problema sério de vazamento de dados/sessão, além de quebrar funcionalidade
(nonce de formulário desatualizado, carrinho errado, etc.). Por isso o cache precisa
de regras de *bypass* baseadas em cookie de sessão, método da requisição (nunca
cachear POST) e rota (`/wp-admin/`, `/wp-login.php`, `/xmlrpc.php`).

## Entrega de código

[`wordpress.conf`](./wordpress.conf) — server block Nginx para WordPress que:
- encaminha `.php` para o worker via FastCGI (`fastcgi_pass unix:/var/run/lsphp/...sock`,
  compatível tanto com LSPHP quanto com PHP-FPM puro — só muda o socket);
- implementa o `try_files $uri $uri/ /index.php?$args;` padrão de permalinks do WP;
- aplica **três** ajustes de performance: `gzip`, `expires`/`Cache-Control` para
  estáticos, e `fastcgi_cache` (full-page cache) com bypass para `wp-admin`, login,
  `POST`, querystring e cookies de usuário logado/carrinho;
- bloqueia acesso direto a `wp-config.php`, `xmlrpc.php` e arquivos `.ht*` por segurança.

Todas as decisões estão comentadas diretamente no arquivo.

### Como validar
```bash
sudo nginx -t                       # valida sintaxe
sudo ln -s /etc/nginx/sites-available/wordpress.conf /etc/nginx/sites-enabled/
sudo systemctl reload nginx

curl -I http://example.com/                       # espera X-FastCGI-Cache: MISS na 1a vez
curl -I http://example.com/                        # espera X-FastCGI-Cache: HIT na 2a vez
curl -I -H "Cookie: wordpress_logged_in_x=1" http://example.com/wp-admin/   # espera BYPASS
```

### O que faria diferente em produção
- Separaria o bloco de `fastcgi_cache_path` e as regras de bypass num `snippet`
  reutilizável, incluído em todos os vhosts, para não duplicar lógica por cliente.
- Adicionaria HTTPS (redirect 80→443, HSTS) — omiti aqui para focar no que a pergunta
  pediu, mas em produção nunca subiria um vhost sem TLS.
- No LiteSpeed "de verdade" (OpenLiteSpeed/Enterprise) o LSCache tem um módulo próprio
  com purge automático por hook do WordPress (plugin oficial LiteSpeed Cache) — em
  produção eu usaria esse plugin em vez de `fastcgi_cache` puro, porque ele invalida o
  cache automaticamente quando um post é editado/publicado, o que o `fastcgi_cache` do
  Nginx não faz sozinho (precisaria de purge manual ou de um módulo `ngx_cache_purge`).
