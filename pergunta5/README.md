# Pergunta 5 — Provisionamento de cliente com Puppet

## Estrutura do módulo

```
puppet/
├── example_site.pp                          # exemplo de uso (chamada do defined type)
└── modules/
    └── configr_client/
        ├── metadata.json
        ├── manifests/
        │   ├── init.pp                      # class: stack base (Nginx + LiteSpeed/LSPHP)
        │   └── site.pp                      # define: provisiona UM cliente
        └── templates/
            ├── vhost.conf.epp                # vhost Nginx do cliente
            └── wp-config.php.epp             # wp-config.php do cliente
```

### Por que `class` para a stack e `define` (define type) para o cliente

- `configr_client` (classe): representa algo que existe **uma única vez por host** —
  os pacotes Nginx/LiteSpeed instalados e os serviços rodando. Uma classe é o
  recurso certo para "singletons" de configuração de máquina.
- `configr_client::site` (defined type): representa algo que se **repete N vezes no
  mesmo host** — cada cliente de hospedagem compartilhada é uma instância. Um
  `define` permite declarar `configr_client::site { 'cliente1.com': ... }` e
  `configr_client::site { 'cliente2.com': ... }` no mesmo catálogo sem conflito,
  cada um com seu próprio usuário, vhost e diretório.

Cada `site` inclui a classe base (`include configr_client`) como dependência — o
Puppet deduplica `include`, então não importa quantos clientes existam, a stack
base só é declarada (e instalada) uma vez.

## Como o módulo garante os 4 requisitos

1. **Stack web ativa (Nginx + LiteSpeed/LSPHP)**: `init.pp` declara `package` e
   `service` para ambos — recursos nativos do Puppet, idempotentes por definição
   (o Puppet só age se o estado real divergir do declarado).

2. **Ambiente isolado do cliente**: `site.pp` cria um `user` de sistema sem shell de
   login (`/usr/sbin/nologin` — o cliente não precisa de acesso a terminal, só ser
   dono dos arquivos), com `managehome => true`, e uma árvore de diretórios com
   permissões `0750` (dono lê/escreve, grupo `www-data` — o worker web — lê, o
   resto sem acesso). Isso isola um cliente do outro no mesmo servidor de
   hospedagem compartilhada.

3. **Virtual host com LSCache**: o `vhost.conf.epp` gera um server block Nginx por
   domínio, com `fastcgi_pass` apontando para um **socket LSPHP exclusivo do
   cliente** (isolamento de processo PHP entre clientes) e regras de
   `fastcgi_cache` (full-page cache) com bypass para `/wp-admin/`, `POST` e
   usuários logados — mesma lógica de cache explicada na Pergunta 2, agora
   parametrizada por domínio.

4. **WordPress instalado com full-page cache ativo**: via `wp-cli`, baixando o
   core, gerando o `wp-config.php` a partir de template, instalando o WordPress e
   ativando o plugin `litespeed-cache`.

## Idempotência — como cada recurso garante isso

| Recurso | Por que é idempotente |
|---|---|
| `package`, `service`, `user`, `file` | Tipos nativos do Puppet: o provider sempre compara o estado atual do sistema com o declarado e só age na diferença. Reaplicar não duplica nem quebra nada. |
| `file` do vhost/`wp-config.php` (via template) | O Puppet só reescreve o arquivo se o conteúdo gerado for diferente do atual; e só dispara `notify => Service['nginx']` (reload) quando o conteúdo de fato mudou. |
| `exec` (download do core, install, plugin) | `exec` **não é idempotente por padrão** — por isso cada um tem uma guarda: `creates => "${doc_root}/wp-load.php"` (só roda se o arquivo ainda não existir) ou `unless => "wp core is-installed ..."` / `unless => "wp plugin is-active ..."` (só roda se o comando de verificação retornar "não"). Isso é o ponto mais importante do módulo: sem essas guardas, rodar o Puppet de novo tentaria reinstalar o WordPress ou reativar o plugin toda vez. |
| `mysql::db` (do módulo puppetlabs/mysql) | Já é idempotente por design da comunidade — verifica se o schema/usuário existe antes de criar. |

Em resumo: **tudo que muda estado é ou um tipo nativo (idempotente de fábrica) ou
um `exec` com uma guarda que consulta o estado real antes de agir.** Isso é o que
garante que aplicar o módulo num cliente já provisionado não gera erro, não
duplica dados e não derruba a sessão de ninguém.

## Premissas assumidas

- Assumi que o MySQL/MariaDB do servidor já é gerenciado por outro módulo/manifesto
  (usei o `puppetlabs/mysql` como dependência para o `mysql::db`, que só cria o
  schema e usuário deste cliente específico — provisionar o servidor de banco em
  si estaria fora do escopo "provisionar um cliente").
- Assumi que o pacote `wp-cli` já está disponível em `/usr/local/bin/wp` no host
  (instalá-lo é responsabilidade da classe base `configr_client`, omiti o detalhe
  aqui para focar na lógica de provisionamento por cliente).
- Os nomes de pacote/serviço do LiteSpeed (`openlitespeed`, `lsws`) variam
  conforme a distro e se é a versão OSS ou Enterprise — deixei como parâmetro
  configurável na classe (`$lsphp_service`) exatamente por isso.
- Senhas (`db_password`, `wp_admin_password`) são parâmetros do tipo `Sensitive`,
  com defaults só para o módulo compilar/exemplificar — nunca usaria esses
  defaults num apply real.

## O que faria diferente em produção

- **Segredos via Hiera + eyaml (ou um vault externo)**, nunca como parâmetro com
  default hardcoded como fiz aqui para simplificar o exemplo. As `wp_admin_password`,
  `db_password` e as `AUTH_KEY`/`SALT` do `wp-config.php` viriam de um backend
  criptografado, uma vez por cliente, para não mudar a cada `puppet apply` (o que
  derrubaria sessões de usuários logados a cada convergência do agente).
- **`Sensitive` também no `wp-config.php.epp`**: hoje eu faço `.unwrap` para
  escrever a senha no arquivo, o que é necessário, mas em produção eu revisaria
  os logs do Puppet Server para garantir que o valor desembrulhado nunca aparece
  em relatórios/diffs do catálogo.
- **Testes automatizados** com `rspec-puppet` (unit) e `serverspec`/`goss` (para
  validar o resultado no host de fato), rodando em CI a cada mudança no módulo.
- **Separar o `exec` do wp-cli por um provider/tipo customizado** (ou usar o
  módulo comunitário `puppet-wordpress`) para ter melhor `noop`/`dry-run` — hoje
  os `exec` funcionam bem com `unless`/`creates`, mas não reportam "o que mudaria"
  tão claramente quanto um tipo nativo em `puppet apply --noop`.
- **Backups do diretório do cliente e do banco antes de qualquer alteração
  estrutural**, e um parâmetro `ensure => absent` no defined type para
  desprovisionar um cliente de forma controlada (hoje o módulo só cobre o
  caminho de criação/convergência, não remoção).
- **Rate-limit e `LimitNPROC`/`cgroup`** por usuário do cliente, para que um site
  problemático não consuma todos os recursos do servidor compartilhado — isso eu
  documentaria como próximo passo, mas não implementei por não estar nos 4
  requisitos pedidos.

## Como "rodar/validar" (sem uma frota Puppet completa)

O enunciado deixa claro que não é exigida uma frota funcional — o que valido é a
sintaxe e a estrutura:

```bash
cd puppet/modules/configr_client
puppet parser validate manifests/init.pp manifests/site.pp
puppet epp validate templates/vhost.conf.epp templates/wp-config.php.epp

# se houver um agente/apply local disponível (ex.: puppet apply em modo standalone):
puppet apply --modulepath=../ ../../example_site.pp --noop
```
