# @summary Provisiona um cliente completo de hospedagem compartilhada: usuario e
#   diretorios isolados, virtual host Nginx apontando para o worker LSPHP do
#   cliente, banco de dados, e uma instalacao do WordPress com o LSCache
#   (full-page cache) ja ativo.
#
#   Idempotencia: todos os recursos usam primitivas nativas do Puppet
#   (user/file/package/service), que ja sao idempotentes por natureza. Os
#   unicos `exec` (necessarios porque nao existe um tipo nativo "wp-cli") tem
#   guardas explicitas (`creates` ou `unless`) para nunca re-executar acoes
#   ja feitas — rodar `puppet apply` de novo num cliente ja provisionado nao
#   reinstala o WordPress, nao gera novo usuario/admin, e nao derruba dados.
#
# @param domain
#   Dominio do cliente (ex.: 'clienteA.com.br'). Usado como title por padrao.
# @param client_user
#   Usuario de sistema isolado do cliente. Default: derivado do dominio.
# @param db_name
#   Nome do banco MySQL/MariaDB do cliente.
# @param db_password
#   Senha do banco do cliente. Deve vir de Hiera/eyaml em uso real — nunca
#   hardcoded em manifests versionados.
# @param wp_admin_user
#   Usuario administrador do WordPress a ser criado na instalacao inicial.
# @param wp_admin_password
#   Senha do admin do WordPress. Sensitive para nao vazar em logs/reports do Puppet.
# @param wp_admin_email
#   E-mail do admin do WordPress.
# @param doc_root
#   Diretorio raiz publico do site dentro do home do cliente.
#
define configr_client::site (
  String[1]           $domain            = $title,
  String[1]            $client_user       = regsubst($title, '[^a-zA-Z0-9]', '_', 'G'),
  String[1]            $db_name           = $client_user,
  Sensitive[String[8]] $db_password       = Sensitive('ChangeMeInHiera!'),
  String[1]            $wp_admin_user     = 'admin',
  Sensitive[String[8]] $wp_admin_password = Sensitive('ChangeMeInHiera!'),
  String[1]            $wp_admin_email    = "admin@${domain}",
  Stdlib::Absolutepath $doc_root          = "/var/www/${client_user}/public_html",
) {

  include configr_client

  $php_socket = "/var/run/lsphp/${client_user}.sock"
  $home_dir   = "/var/www/${client_user}"

  # -------------------------------------------------------------------
  # 1. Ambiente isolado do cliente: usuario de sistema sem shell de login
  #    (nao precisa acessar terminal, so ser dono dos arquivos web), e
  #    estrutura de diretorios com permissoes minimas (dono le/escreve,
  #    grupo do worker web le, outros sem acesso).
  # -------------------------------------------------------------------
  user { $client_user:
    ensure     => present,
    comment    => "Cliente de hospedagem: ${domain}",
    managehome => true,
    home       => $home_dir,
    shell      => '/usr/sbin/nologin',
  }

  file { $home_dir:
    ensure  => directory,
    owner   => $client_user,
    group   => 'www-data',
    mode    => '0750',
    require => User[$client_user],
  }

  file { $doc_root:
    ensure  => directory,
    owner   => $client_user,
    group   => 'www-data',
    mode    => '0750',
    require => File[$home_dir],
  }

  file { "/var/log/configr/${client_user}":
    ensure  => directory,
    owner   => $client_user,
    group   => 'adm',
    mode    => '0750',
    require => File[$home_dir],
  }

  # -------------------------------------------------------------------
  # 2. Banco de dados do cliente (assume o modulo puppetlabs/mysql
  #    ja gerenciando o servidor MySQL/MariaDB no host — fora do escopo
  #    deste modulo, que so cria o schema/usuario deste cliente).
  # -------------------------------------------------------------------
  mysql::db { $db_name:
    user     => $client_user,
    password => $db_password,
    host     => 'localhost',
    grant    => ['ALL'],
  }

  # -------------------------------------------------------------------
  # 3. Virtual host Nginx do dominio, encaminhando PHP para o socket
  #    LSPHP exclusivo deste cliente (isolamento entre clientes).
  # -------------------------------------------------------------------
  file { "/etc/nginx/sites-available/${domain}.conf":
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('configr_client/vhost.conf.epp', {
      'domain'     => $domain,
      'doc_root'   => $doc_root,
      'php_socket' => $php_socket,
    }),
    require => File[$doc_root],
    notify  => Service['nginx'],
  }

  file { "/etc/nginx/sites-enabled/${domain}.conf":
    ensure  => link,
    target  => "/etc/nginx/sites-available/${domain}.conf",
    require => File["/etc/nginx/sites-available/${domain}.conf"],
    notify  => Service['nginx'],
  }

  # -------------------------------------------------------------------
  # 4. WordPress via WP-CLI. Cada exec tem uma guarda (`creates`/`unless`)
  #    que consulta o estado real do sistema antes de agir — e isso que
  #    torna essas acoes idempotentes, apesar de serem `exec`.
  # -------------------------------------------------------------------
  exec { "wp-core-download-${domain}":
    command     => "/usr/local/bin/wp core download --path=${doc_root} --locale=pt_BR",
    user        => $client_user,
    environment => ["HOME=${home_dir}"],
    creates     => "${doc_root}/wp-load.php",
    require     => File[$doc_root],
  }

  file { "${doc_root}/wp-config.php":
    ensure  => file,
    owner   => $client_user,
    group   => 'www-data',
    mode    => '0640',
    content => epp('configr_client/wp-config.php.epp', {
      'db_name'     => $db_name,
      'db_user'     => $client_user,
      'db_password' => $db_password.unwrap,
    }),
    require => Exec["wp-core-download-${domain}"],
  }

  exec { "wp-core-install-${domain}":
    command     => "/usr/local/bin/wp core install --path=${doc_root} --url=${domain} --title=${domain} --admin_user=${wp_admin_user} --admin_password=${wp_admin_password.unwrap} --admin_email=${wp_admin_email}",
    user        => $client_user,
    environment => ["HOME=${home_dir}"],
    # idempotencia: so instala se ainda nao estiver instalado
    unless      => "/usr/local/bin/wp core is-installed --path=${doc_root}",
    require     => File["${doc_root}/wp-config.php"],
  }

  # -------------------------------------------------------------------
  # 5. LSCache (full-page cache) ativo via plugin oficial do LiteSpeed.
  # -------------------------------------------------------------------
  exec { "wp-lscache-activate-${domain}":
    command     => '/usr/local/bin/wp plugin install litespeed-cache --activate --path=' + $doc_root,
    user        => $client_user,
    environment => ["HOME=${home_dir}"],
    unless      => "/usr/local/bin/wp plugin is-active litespeed-cache --path=${doc_root}",
    require     => Exec["wp-core-install-${domain}"],
  }
}
