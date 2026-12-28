# hackathon-catijr-2026 — Arremate

Sistema de leilões online em tempo real. API Node/Express + Prisma (PostgreSQL) + Redis +
Socket.IO, front React servido por nginx em produção. Um leilão pode ser um **lote com vários
itens** (até 10): o vencedor leva todos. Detalhes de arquitetura e regras em
[`AGENTS.md`](./AGENTS.md); guia da API em [`api/README.md`](./api/README.md).

- **Sistema publicado:** _preencher com a URL pública_

## Contas de demonstração (RNF04)

Criadas pelo seed. Senha de todas: **`arremate123`**.

| E-mail | Papel no seed |
|---|---|
| `marina@arremate.dev` | comitente: lote Em andamento com lances, vendido, agendado |
| `rafael@arremate.dev` | comitente: leilão que abre em 2 min, encerrado sem lances, cancelado |
| `ana@arremate.dev`, `bruno@arremate.dev`, `carla@arremate.dev` | compradores (já deram lances) |

```bash
# dev (na pasta api/)
npm run db:seed              # cria os dados (não duplica)
npm run db:seed -- --sala    # + um lote novo Em andamento (10 min), bom para a demo
npm run db:seed -- --reset   # apaga TUDO e recria

# produção (na pasta do compose.yml do servidor)
docker compose exec arremate seed
docker compose exec arremate seed --sala
```

## Desenvolvimento (RNF03)

Precisa do [Node.js 24](https://nodejs.org/) e do Docker, usado só para os bancos.

```bash
docker compose up -d          # PostgreSQL :5432 e Redis :6379

cd api
cp .env.example .env
npm install
npm run db:deploy             # cria as tabelas (repita quando houver migration nova)
npm run db:seed               # dados de demonstração
npm run dev                   # API em http://localhost:3333
```

Em outro terminal:

```bash
cd app
npm install
npm run dev                   # site em http://localhost:5173
```

Use sempre o endereço do site: o Vite repassa `/api` e `/uploads` para a API, como o nginx faz em
produção.

Testes:

```bash
cd api && npm test            # testes da API (precisam dos bancos do compose no ar)
cd app && npm run test:e2e    # Playwright: jornada de lance com 4 navegadores (precisa de tudo rodando)
# primeira vez: cd app && npx playwright install chromium
```

## Decisões da equipe (seção 8)

| Requisito | Decisão | Por quê |
|---|---|---|
| RF02 sessão | Cookies httpOnly: access token de 15 min + refresh de 7 dias, rotativo (renova com o uso). Cada lance reconfere a sessão. | Cookie httpOnly não é lido por JS; refresh rotativo derruba sessão roubada. |
| RF05/RF06 limites | 3–8 fotos JPG/PNG/WebP de até 5 MB (conteúdo conferido pelos bytes); título 3–100; início de 1 min a 30 dias; duração de 1 min a 7 dias; lote de até 10 itens. Tudo no `.env`. | Leilão curto para a demo sem mexer em código. |
| Fotos (RF07 riscado) | Arquivos crus no disco da VM (pasta `data/uploads`), servidos pelo nginx com cache de 1 ano. | Com 1 vCPU / 1 GB, o MinIO consumia memória que a VM não tinha. |
| RF09 tempo real | Socket.IO com adapter Redis. Sala mostra todos os lances (ranking); nome abreviado “Marina T.”. | Reconexão automática e salas prontas; o adapter permite várias instâncias. |
| RF11 concorrência | PostgreSQL decide: transação com `SELECT … FOR UPDATE` na linha do leilão. O evento só sai depois do COMMIT. | Simples de provar correto; lance, edição, cancelamento e fechamento travam a mesma linha. |
| RF12 reenvio | Chave de idempotência gerada no navegador; Redis devolve o resultado original e um índice único no banco garante mesmo sem Redis. | Clique duplo e rede instável não criam segundo lance. |
| RF13 anti-rajada | 500 ms entre lances do mesmo usuário; reenvio com a mesma chave não conta. | Não pune reenvio legítimo nem bloqueia outras pessoas. |
| RF14 lance mínimo | Tabela de incrementos de referência (R$ 1 até R$ 99,99 … R$ 500 acima de R$ 25 mil). | Previsível e fácil de explicar. |
| RF15 prorrogação | Lance com menos de 2 min no relógio leva o término a 2 min depois dele; máximo de 30 min acumulados. | Dá chance de resposta sem esticar para sempre. |
| RF18 queda | Ao subir, todo leilão com `startsAt <= agora` ainda não finalizado vira Cancelado (`AUCTION_CANCEL_RUNNING_ON_BOOT`); os lances da sala vão para o histórico. Durante a disputa os lances ficam só no Redis e vão ao PostgreSQL no fechamento. | _Ver observação no AGENTS.md (conflito com RN01)._ |
| RF20/RF21 listagem e busca | Abertos por padrão (ao vivo primeiro); filtros combináveis de texto, categorias e estado; busca ignora acentos e maiúsculas (`unaccent`); “carregar mais” de 12 em 12. | “camera” acha “Câmera”; a página não carrega tudo de uma vez. |
| RF22 comitentes | Busca por pedaço do nome; só aparece quem já anunciou. Conta excluída vira “Conta excluída” e o histórico fica. | Perfil público sem e-mail; leilões e lances nunca são apagados (RF08). |
| RF23 edição | Matriz de referência: > 30 min do início tudo; ≤ 30 min nada; em andamento só acrescentar texto. Vale também para fotos e dados dos itens. | Nada muda depois que alguém pode ter decidido dar lance. |
| RNF01 VM | Uma única imagem Docker com nginx (front + proxy + fotos), API Node, PostgreSQL e Redis, construída no GitHub Actions. | Instalar é copiar um arquivo; cabe em 1 vCPU / 1 GB (≈ 155 MB em repouso) e nada é construído na VM. |

## Deploy (produção)

A imagem `ghcr.io/jsantos43/arremate` contém tudo: PostgreSQL, Redis, API e nginx com o front. No
servidor basta o Docker e o arquivo [`deploy/compose.yml`](./deploy/compose.yml):

```bash
mkdir arremate && cd arremate
# copie o deploy/compose.yml para cá e ajuste a porta, o BASE_PATH e a pasta de dados
docker compose up -d
```

As tabelas são criadas e atualizadas sozinhas quando o container inicia.

### Domínio próprio ou rota de um domínio

O endereço é definido só pelo `BASE_PATH`, sem construir outra imagem:

| `BASE_PATH` | Endereço |
|---|---|
| `""` | `arremate.meusite.com` ou `meusite.com` |
| `"/arremate"` | `meusite.com/arremate` |

O nginx do servidor repassa as requisições para a porta publicada. O caminho do `location` é o mesmo do
`BASE_PATH` (com ele vazio, use `location /`), e o `proxy_pass` não leva barra no fim:

```nginx
location /arremate {
    proxy_pass http://127.0.0.1:9001;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    # Lances em tempo real (WebSocket)
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    # Fotos: o padrão do nginx recusa envios acima de 1 MB
    client_max_body_size 50m;
}
```

O login funciona em HTTP e em HTTPS. Em HTTPS os cookies recebem a marca `Secure`, o que depende do
`X-Forwarded-Proto` acima. Prefira **HTTPS** em sites abertos na internet: em HTTP, senhas e cookies
passam pela rede sem criptografia.

### Dados

Tudo que precisa ser guardado fica em `/data`, que o compose liga à pasta `./data` do servidor:

| Pasta | Conteúdo |
|---|---|
| `data/postgres/` | banco de dados |
| `data/redis/` | salas Em andamento (os lances só vão para o banco no fechamento) |
| `data/uploads/` | fotos dos itens |
| `data/jwt_secret` | segredo do login, gerado na primeira execução |

Não copie a pasta com o container ligado: a cópia do banco pode sair corrompida.

| Tarefa | Comando |
|---|---|
| Atualizar | `docker compose pull && docker compose up -d` |
| Voltar de versão | troque `latest` pelo hash do commit no `compose.yml` e rode `docker compose up -d` |
| Ver logs | `docker compose logs -f` |
| Backup do banco com o site no ar | `docker compose exec -T arremate pg_dump -U leilao --clean --if-exists leilao > backup.sql` |
| Restaurar o banco | `docker compose exec -T arremate psql -U leilao leilao < backup.sql` |
| Migrar de servidor | `docker compose down`, copie a pasta inteira (com `sudo`, mantendo donos e permissões) e rode `docker compose up -d` no novo |

> Reiniciar o container (inclusive ao atualizar) cancela os leilões que estiverem Em andamento, pela regra
> de queda (RF18). Atualize fora das disputas ou defina `AUCTION_CANCEL_RUNNING_ON_BOOT: 'false'` no
> `environment` para elas continuarem de onde pararam.

Os limites do leilão (`AUCTION_*`, `ITEM_*`…) também podem ser passados no `environment`; veja
[`api/.env.example`](./api/.env.example).

### Publicação da imagem

Cada push na `main` faz o GitHub Actions
([`imagem.yml`](./.github/workflows/imagem.yml)) gerar e publicar uma imagem nova. O servidor não é
alterado: para atualizá-lo, rode o comando "Atualizar" da tabela acima. Na primeira publicação, confira em
*Packages* no GitHub se o pacote está público; se estiver privado, o servidor precisa de `docker login ghcr.io`.

### Vindo do deploy antigo (`compose.prod.yml`)

Com a versão antiga ainda no ar, na pasta dela:

```bash
docker compose -f compose.prod.yml exec -T postgres pg_dump -U leilao --clean --if-exists leilao > backup.sql
docker compose -f compose.prod.yml cp api:/data/uploads ./uploads-antigo
```

Suba a imagem nova, restaure o `backup.sql` com o comando da tabela, copie o conteúdo de
`uploads-antigo/` para `data/uploads/` e rode `docker compose restart`. Só apague os volumes antigos
depois de conferir o site.
