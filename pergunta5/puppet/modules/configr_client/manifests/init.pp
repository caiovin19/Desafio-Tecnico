# @summary Instala e garante ativa a stack web comum a todos os clientes: Nginx na
#   borda e LiteSpeed/LSPHP como worker PHP. E' incluida (uma unica vez, o Puppet
#   deduplica `include`) por cada configr_client::site, ja que todo cliente depende
#   dela, mas ela mesma nao e por-cliente.
#
# @param packages
#   Pacotes da stack base a instalar no host.
# @param lsphp_service
#   Nome do servico systemd do LiteSpeed (varia conforme o pacote/instalacao).
class configr_client (
  Array[String[1]] $packages     = ['nginx', 'openlitespeed', 'lsphp81'],
  String[1]         $lsphp_service = 'lsws',
) {

  package { $packages:
    ensure => installed,
  }

  service { 'nginx':
    ensure  => running,
    enable  => true,
    require => Package['nginx'],
  }

  # O LiteSpeed roda o worker LSPHP dentro do proprio processo/servico do
  # servidor LiteSpeed (lsws), diferente do PHP-FPM que e um servico a parte.
  service { $lsphp_service:
    ensure  => running,
    enable  => true,
    require => Package['openlitespeed'],
  }

  # Diretorio base onde ficam os sockets FastCGI do LSPHP por cliente,
  # criado uma vez aqui (compartilhado por todos os sites).
  file { '/var/run/lsphp':
    ensure => directory,
    owner  => 'www-data',
    group  => 'www-data',
    mode   => '0750',
  }
}
