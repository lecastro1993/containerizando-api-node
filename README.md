# Do Dev à Produção: Containerizando uma API Node.js

## Sobre a entrega

Esta entrega adiciona a infraestrutura de containers à API de feature flags sem modificar `src/`, os scripts npm, as migrações, `package.json`, `package-lock.json` ou `tsconfig.json`. O `Dockerfile` único separa os estágios `dev`, `build` e `production`; o Compose de desenvolvimento oferece reload, banco descartável, healthchecks, migração automática e Adminer opcional.

Em produção, a imagem publicada contém somente o JavaScript compilado e dependências de runtime, executa como usuário não-root, possui healthcheck e labels OCI e é consumida por `compose.prod.yaml`. O build publicado usa as plataformas `linux/amd64` e `linux/arm64`, além de SBOM e provenance.

## Imagem no Docker Hub

Repositório público: https://hub.docker.com/r/lecastro1993/flags-api

```bash
docker pull lecastro1993/flags-api:1.0.0
```

O manifest publicado tem digest `sha256:05ff34ed09ceb7fb32cb0d909edcafd162e5b1817672dd45b74dac510d0a50f0`; as tags `1.0.0` e `latest` apontam para esse mesmo digest. A imagem contém os manifests de `linux/amd64` e `linux/arm64` e suas attestations de SBOM/provenance.

Após `docker pull --platform linux/amd64`, a medição registrada foi de 181 MB para `production` e 210 MB para a imagem `dev`. A produção é 29 MB (13,8%) menor por não carregar TypeScript, `tsx`, npm e devDependencies.

```bash
docker image ls lecastro1993/flags-api
```

## Decisões técnicas

A imagem de produção usa `node:22.23.2-alpine`, com versão explícita. Alpine mantém o runtime Node 22 exigido, reduz o tamanho e a superfície de pacotes; a aplicação e suas dependências não exigem bibliotecas nativas incompatíveis com musl. `node:22.23.2-bookworm-slim` foi considerada como alternativa: oferece compatibilidade mais ampla com binários glibc, mas adiciona tamanho e pacotes ao sistema sem benefício para esta API.

O Dockerfile copia `package.json` e `package-lock.json` antes do código. Os `npm ci` usam `RUN --mount=type=cache` no cache do npm, então mudanças em `src/` reaproveitam a camada de dependências. O estágio `build` compila o TypeScript; o estágio final instala apenas dependências de produção e copia somente `dist/`.

## Como rodar (desenvolvimento)

```bash
cp .env.example .env
docker compose up -d
docker compose ps
curl -f http://localhost:3000/health
curl -f http://localhost:3000/flags
```

As migrações são executadas automaticamente antes do servidor. Para acompanhar o reload e o watch do Compose:

```bash
docker compose watch
```

Alterações em `src/` são sincronizadas para `/app/src` e o `tsx watch` recarrega a API; alterações em `package.json` acionam rebuild. O Adminer é ativado pelo profile `tools`:

```bash
docker compose --profile tools up -d
```

Acesse http://localhost:8081 usando servidor `db` e as credenciais locais de `.env`.

## Como rodar (produção)

```bash
cp .env.example .env
docker compose -f compose.prod.yaml pull
docker compose -f compose.prod.yaml up -d
docker compose -f compose.prod.yaml ps
curl -f http://localhost:3000/health
curl -f http://localhost:3000/flags
```

O Compose de produção não contém `build`, não monta código-fonte, usa a tag semver publicada e executa `dist/db/migrate.js` automaticamente antes da API. App e banco têm política de restart, limites de CPU/memória e healthchecks.

## Segurança e supply chain

Publicação multi-arch com attestations:

```bash
docker buildx create --name flags-builder --driver docker-container --use
docker login
docker buildx build --builder flags-builder \
  --platform linux/amd64,linux/arm64 --target production \
  --build-arg VERSION=1.0.0 --sbom=true --provenance=true \
  -t lecastro1993/flags-api:1.0.0 \
  -t lecastro1993/flags-api:latest --push .
```

Verificações:

```bash
docker buildx imagetools inspect lecastro1993/flags-api:1.0.0
docker image inspect lecastro1993/flags-api:1.0.0 \
  --format 'User={{.Config.User}} Healthcheck={{json .Config.Healthcheck}} Labels={{json .Config.Labels}}'
docker scout cves lecastro1993/flags-api:1.0.0 | tee reports/scout-cves.txt
docker scout cves --only-severity critical --only-fixed lecastro1993/flags-api:1.0.0
```

O relatório versionado em `reports/scout-cves.txt` registra a execução publicada: 0 CRITICAL, 20 HIGH, 22 MEDIUM, 4 LOW e 9 sem classificação. As HIGH observadas no relatório são:

| CVE | Componente | Correção indicada |
|---|---|---|
| CVE-2026-123863, CVE-2026-123872, CVE-2026-123864, CVE-2026-123874, CVE-2026-123866, CVE-2026-123865 | Node 22 | 22.23.5 |
| CVE-2026-143948, CVE-2026-143942, CVE-2026-143941, CVE-2026-143943 | Node 22 | 22.24.0 |
| CVE-2026-106069, CVE-2026-105482 | Node 22 | 22.23.4 |
| CVE-2026-140044 (3 ocorrências), CVE-2026-124747 (3 ocorrências) | Alpine/busybox | 1.38.0-r9 / 1.38.0-r12 |
| CVE-2026-107891 (2 ocorrências) | Alpine/musl | 1.2.6-r6 |

O `Dockerfile` usa Node `22.23.2`, eliminando as CVEs corrigidas nessa versão, e aplica overrides de `body-parser`/`proxy-addr` somente na imagem final para evitar versões vulneráveis do lock-base sem alterar o lock versionado. O plano para as HIGH remanescentes é republicar assim que Node 22.23.5/22.24.0 e os pacotes Alpine corrigidos estiverem disponíveis na base oficial, regenerando o relatório Scout. O gate `--only-severity critical --only-fixed` retorna zero; a base continua fixada por versão, nunca `latest`.

## Validação

| Critério | Comando de verificação |
|---|---|
| Estágios e cache | `docker build --target dev .` e `docker build --target production .`; inspeção do `Dockerfile` |
| `.dockerignore` | `sed -n '1,120p' .dockerignore` e `docker build .` |
| Dev, migração e API | `cp .env.example .env && docker compose up -d`; `curl -f http://localhost:3000/health` e `/flags` |
| DB saudável/dependência | `docker compose ps` e `docker compose config` |
| Watch | `docker compose watch`; alterar `src/` e `package.json` |
| Adminer | `docker compose --profile tools up -d`; abrir `http://localhost:8081` |
| Não-root | `docker compose exec app id -u` deve ser diferente de `0` |
| Multi-arch/attestations | `docker buildx imagetools inspect lecastro1993/flags-api:1.0.0` |
| Tags/digest | comparar o digest de `1.0.0` e `latest` com `docker buildx imagetools inspect` |
| Tamanho | `docker pull --platform linux/amd64 ...` e `docker image ls` (até 350 MB) |
| User, healthcheck e labels | `docker image inspect ... --format ...` |
| Encerramento | `time docker stop <container>` (menos de 10 s) |
| Scout | `docker scout cves ... | tee reports/scout-cves.txt` e `--only-severity critical --only-fixed` |
| Produção | `docker compose -f compose.prod.yaml up -d`; `ps` deve mostrar app/db `healthy` |
| Código preservado | `git diff -- src package.json package-lock.json tsconfig.json` sem saída |

`.env.example` contém apenas credenciais locais de desenvolvimento; `.env` é ignorado pelo Git. Em produção real, os segredos devem vir de um gerenciador de segredos.
