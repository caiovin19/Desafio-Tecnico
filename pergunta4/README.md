# Pergunta 4 — Containers (Docker)

## Vantagem de usar containers em vez de configurar tudo manualmente

Configurar manualmente um servidor (instalar Nginx, PHP-FPM, MariaDB, ajustar
versões, extensões, permissões) é um processo que depende do estado exato daquela
máquina — funciona "naquele servidor", mas reproduzir o mesmo ambiente em outra
máquina (dev de outro funcionário, homologação, produção) é propenso a divergências
("na minha máquina funciona"). Containers empacotam a aplicação **junto com suas
dependências e versões exatas**, então o mesmo `docker-compose.yml` sobe um ambiente
idêntico em qualquer host com Docker — dev, CI, ou produção. Isso também facilita
isolar múltiplos clientes/ambientes na mesma máquina física sem que um interfira no
outro (versões diferentes de PHP por cliente, por exemplo), e torna o ambiente
descartável: destruir e recriar do zero leva segundos, o que ajuda demais em debug.

## Idempotência nesse contexto

Idempotência aqui significa que **aplicar a mesma definição várias vezes produz o
mesmo resultado final**, sem efeitos colaterais cumulativos. Rodar `docker compose up`
num ambiente já configurado não recria os containers do zero nem apaga dados: o Compose
compara o estado desejado (o YAML) com o estado atual e só recria o que mudou. Como o
volume do MariaDB é nomeado (`mariadb_data`) e não uma pasta anônima, os dados
persistem entre essas execuções — rodar `up` de novo não reseta o banco, só garante
que os containers estejam no estado descrito no compose (recriando apenas se a imagem
ou a config de um serviço específico mudou).

## Entrega de código

- [`docker-compose.yml`](./docker-compose.yml) — sobe 3 serviços:
  - `nginx` (alpine), servindo `./src` e roteando `.php` para o `php` via FastCGI;
  - `php` (`php:8.2-fpm-alpine`), com `./src` montado como volume (bind mount, para
    editar código local e ver refletido sem rebuild);
  - `mariadb`, com volume **nomeado** (`mariadb_data`) para persistência real entre
    restarts e `docker compose down`/`up`.
- [`nginx/default.conf`](./nginx/default.conf) — vhost mínimo repassando PHP para
  `php:9000` (nome do serviço resolvido pela rede interna do Compose).
- [`src/index.php`](./src/index.php) — tenta conectar no MariaDB via PDO (prova que a
  rede entre os 3 serviços funciona) e chama `phpinfo()`.

### Como rodar / validar
```bash
docker compose up -d
docker compose ps                     # os 3 servicos "running"
curl http://localhost:8080/           # deve mostrar "Conexao com MariaDB: OK" + phpinfo()

# validar persistencia:
docker compose down
docker compose up -d
# o banco appdb continua existindo, sem precisar recriar usuario/schema
docker compose exec mariadb mysql -uappuser -papppassword -e "SHOW DATABASES;" appdb
```

### Premissas assumidas
- Ambiente de **desenvolvimento local**, então usei senhas simples fixas no compose —
  em produção isso viria de secrets/variáveis de ambiente fora do versionamento.
- Porta `8080` no host para não colidir com um Nginx eventualmente já rodando na 80.

### O que faria diferente em produção
- Nunca hardcodaria credenciais no `docker-compose.yml` versionado — usaria um
  `.env` fora do Git (ou Docker secrets/Vault).
- Adicionaria `healthcheck:` em cada serviço e `depends_on: condition:
  service_healthy`, para o Nginx só subir depois que o PHP-FPM (e este depois do
  MariaDB) estiver de fato pronto, não só "container iniciado".
- Buildaria uma imagem própria do PHP (Dockerfile) com as extensões necessárias
  (`pdo_mysql`, `opcache`, etc.) fixadas, em vez de depender da imagem base crua.
