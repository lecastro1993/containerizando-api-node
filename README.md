# Do Dev à Produção: Containerizando uma API Node.js

## Sobre a entrega

Esta entrega adiciona uma camada completa de containers para a API de feature flags, sem alterar o código da aplicação. O `Dockerfile` usa os estágios `dev`, `build` e `production`; o Compose de desenvolvimento prioriza reload e ferramentas; o Compose de produção consome somente a imagem publicada e mantém o banco em volume nomeado.

As migrações são executadas automaticamente antes do processo da API em ambos os ambientes. A imagem final usa apenas o `dist/` compilado e dependências de produção, roda como usuário não-root e possui healthcheck, labels OCI e instruções de build com SBOM/provenance.

## Imagem no Docker Hub

A imagem publicada está no repositório público `lecastro1993/flags-api`. Mantenha o mesmo valor em `DOCKERHUB_REPO` no `.env`:

```bash
export DOCKERHUB_REPO=lecastro1993/flags-api
docker pull "$DOCKERHUB_REPO:1.0.0"
```

Repositório: https://hub.docker.com/r/lecastro1993/flags-api

O digest do manifest publicado é `sha256:49da3a5673041c9bdece6f28c3ba27ff77206459bc3618a23da5ad3bea07f88a` (as tags `1.0.0` e `latest` apontam para o mesmo manifest):

```bash
docker buildx imagetools inspect "$DOCKERHUB_REPO:1.0.0"
docker buildx imagetools inspect "$DOCKERHUB_REPO:latest"
```

Após o pull amd64, a imagem de produção tem `175 MB`, contra `205 MB` da imagem dev — redução de `30 MB` (14,6%). A produção é menor porque não contém TypeScript, `tsx`, npm nem devDependencies:

```bash
docker image ls "$DOCKERHUB_REPO" --format 'table {{.Repository}}\t{{.Tag}}\t{{.Size}}'
```

## Decisões técnicas

A produção usa `node:22.23.0-alpine`: é uma base pequena, compatível com Node 22 exigido pelo projeto e contém o runtime necessário. Uma alternativa seria `node:22.23.0-bookworm-slim`, que tende a oferecer maior compatibilidade com módulos nativos e ferramentas Debian, mas acrescenta tamanho e pacotes ao sistema. Como esta aplicação usa dependências compatíveis com Alpine, a base Alpine reduz a superfície e fica confortavelmente abaixo do limite de 350 MB.

O Dockerfile copia `package.json` e `package-lock.json` antes do código e usa `RUN --mount=type=cache,target=/home/node/.npm,sharing=locked` em todos os `npm ci`. Assim, mudanças em `src/` reutilizam a camada de dependências. O estágio `build` compila o TypeScript; `production` instala apenas dependências de runtime e copia somente `dist/`.

## Como rodar (desenvolvimento)

```bash
cp .env.example .env
docker compose up
```

A API fica em http://localhost:3000. As migrações rodam antes do `npm run dev`; valide com:

```bash
curl -i http://localhost:3000/health
curl -i http://localhost:3000/flags
docker compose exec app id -u
```

Para o watch do Compose, use uma segunda sessão:

```bash
docker compose watch
```

Alterações em `src/` são sincronizadas para o container e o `tsx watch` recarrega a aplicação. Alterações em `package.json` acionam rebuild. O Adminer é opcional:

```bash
docker compose --profile tools up -d
```

Acesse http://localhost:8081 com servidor `db` e as credenciais do `.env`.

## Como rodar (produção)

Depois de publicar a imagem e ajustar `DOCKERHUB_REPO` no `.env`:

```bash
cp .env.example .env
docker compose -f compose.prod.yaml pull
docker compose -f compose.prod.yaml up -d
docker compose -f compose.prod.yaml ps
curl -i http://localhost:3000/health
curl -i http://localhost:3000/flags
```

O serviço de produção não possui `build`, não monta código-fonte e executa as migrações compiladas antes da API.

## Publicação multi-arch e supply chain

Crie/selecione um builder capaz de emular arm64, faça login no Docker Hub e publique as duas tags:

```bash
docker buildx create --name flags-builder --driver docker-container --use
docker login
docker buildx build --builder flags-builder \
  --platform linux/amd64,linux/arm64 \
  --target production \
  --build-arg VERSION=1.0.0 \
  --sbom=true --provenance=true \
  -t "$DOCKERHUB_REPO:1.0.0" -t "$DOCKERHUB_REPO:latest" \
  --push .
```

Verifique usuário, healthcheck, labels e attestations:

```bash
docker pull --platform linux/amd64 "$DOCKERHUB_REPO:1.0.0"
docker image inspect "$DOCKERHUB_REPO:1.0.0" \
  --format 'User={{.Config.User}} Healthcheck={{json .Config.Healthcheck}} Labels={{json .Config.Labels}}'
docker buildx imagetools inspect "$DOCKERHUB_REPO:1.0.0"
```

O relatório deve ser gerado e versionado assim:

```bash
docker scout cves "$DOCKERHUB_REPO:1.0.0" | tee reports/scout-cves.txt
docker scout cves --only-severity critical --only-fixed "$DOCKERHUB_REPO:1.0.0"
```

O arquivo `reports/scout-cves.txt` registra a execução contra a imagem publicada. O critério de aceite exige zero CRITICAL com correção disponível; eventuais HIGH e CRITICAL sem correção estão anotadas no próprio relatório com versão afetada, correção disponível ou inexistente e plano de atualização da base.

## Validação

| Critério | Comando/evidência |
|---|---|
| Estágios e cache | `docker build --target dev .` e `docker build --target production .`; inspeção do Dockerfile |
| Compose dev, migração e API | `cp .env.example .env && docker compose up -d`; `curl -f http://localhost:3000/health` e `curl -f http://localhost:3000/flags` |
| DB saudável e dependência | `docker compose ps`; `docker compose config` |
| Watch | `docker compose watch`; editar `src/`; editar `package.json` e observar rebuild |
| Adminer | `docker compose --profile tools up -d`; abrir `http://localhost:8081` |
| Não-root | `docker compose exec app id -u` retorna UID diferente de `0` |
| Multi-arch | `docker buildx imagetools inspect "$DOCKERHUB_REPO:1.0.0"` lista `linux/amd64` e `linux/arm64` |
| SBOM/provenance | `docker buildx imagetools inspect "$DOCKERHUB_REPO:1.0.0"` exibe as attestations |
| Tags e tamanho | comparar digest de `1.0.0`/ `latest`; `docker image ls` após pull amd64 |
| Imagem segura | `docker image inspect` verifica `User`, `Healthcheck` e as quatro labels OCI |
| Encerramento | `time docker stop <container>` deve concluir em menos de 10 segundos |
| Scout | `docker scout cves ... | tee reports/scout-cves.txt` e comando `--only-severity critical --only-fixed` |
| Compose prod | `docker compose -f compose.prod.yaml up -d`; `docker compose -f compose.prod.yaml ps` mostra `healthy` |
| Código preservado | `git diff -- src package.json package-lock.json tsconfig.json` não deve produzir saída |

## Variáveis e credenciais

`.env.example` contém somente credenciais locais de desenvolvimento. `.env` é ignorado pelo Git. Em produção real, os valores devem vir de um gerenciador de segredos; aqui o arquivo existe apenas para permitir a reprodução local do desafio.

