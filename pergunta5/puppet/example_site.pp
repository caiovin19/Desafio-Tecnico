# Exemplo de uso do modulo configr_client — como um novo cliente seria
# provisionado. Em producao, os parametros sensiveis (senhas) viriam de
# Hiera + eyaml, nunca hardcoded aqui.

configr_client::site { 'clienteexemplo.com.br':
  db_password       => Sensitive('S3nhaDoBancoAqui!'),
  wp_admin_user     => 'admin',
  wp_admin_password => Sensitive('S3nhaDoAdminAqui!'),
  wp_admin_email    => 'ti@clienteexemplo.com.br',
}
