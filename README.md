# Desafio Técnico — Analista de Infraestrutura Web (Linux) — Configr

Repositório com as 5 entregas do desafio técnico, uma pasta por pergunta.

**Aviso de transparência (conforme pedido no próprio enunciado):** usei apoio de IA
para pesquisar, estruturar e redigir parte deste material — o próprio documento do
desafio autoriza e pede esse requisito explicitamente. As decisões técnicas, as
premissas assumidas e a revisão final são minhas.

## Estrutura

| Pasta | Tema | Entrega de código |
|---|---|---|
| [`pergunta1/`](./pergunta1) | Linux e resolução de problemas (erro 502) | `health_check.sh` |
| [`pergunta2/`](./pergunta2) | Nginx + LiteSpeed para WordPress | `wordpress.conf` |
| [`pergunta3/`](./pergunta3) | E-mail e deliverability (Exim) | `check_email_deliverability.sh` |
| [`pergunta4/`](./pergunta4) | Containers (Docker) | `docker-compose.yml` |
| [`pergunta5/`](./pergunta5) | Provisionamento de cliente com Puppet | módulo `configr_client/` |

Cada pasta tem seu próprio `README.md` com:
- a parte teórica da pergunta;
- a explicação das decisões tomadas na entrega de código;
- como rodar/validar aquela entrega;
- premissas assumidas e o que seria feito diferente em produção.

## Ambiente usado para testar

VM Ubuntu 22.04 LTS local (Pergunta 1, 2, 3 e 5) e Docker local (Pergunta 4).
