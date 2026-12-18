# UTK Knapsack

A [Hyku Knapsack](https://github.com/samvera-labs/hyku_knapsack) for the University of Tennessee,
Knoxville. The Knapsack is a Rails engine that wraps Hyku: Hyku itself lives in the `hyrax-webapp/`
submodule, and this repository holds only what is unique to UTK or differs from Hyku.

Precedence is inverted from a normal Rails app: the engine overrides the application. Views,
translations, decorators, and initializers here win over their `hyrax-webapp/` counterparts.

Knapsack major versions track Hyku major versions; this is Knapsack 7, so it targets Hyku 7.

## Setup

```bash
git clone https://github.com/notch8/utk_knapsack.git
cd utk_knapsack
git remote add prime https://github.com/samvera-labs/hyku_knapsack
git submodule init && git submodule update
git branch required_for_knapsack_instances origin/required_for_knapsack_instances
```

Three things have to be true before the stack boots:

- **The submodule is populated.** A fresh clone leaves `hyrax-webapp/` empty and `bin/rails` says so.
- **A local `required_for_knapsack_instances` branch exists.** Hyku's Gemfile pins `hyku_knapsack`
  to that branch and bundler resolves it against this checkout, so the branch has to exist locally.
  CI does the same thing through `bin/checkout_all.sh`.
- **`prime` points at `samvera-labs/hyku_knapsack`**, the upstream Knapsack. `origin` is UTK's repo;
  Hyku prime is `samvera/hyku`, the submodule's remote.

## Running the stack

This is a Fedora-free stack. Wings is off, so Hyrax stores everything in Postgres through Valkyrie
and no `fcrepo` container starts. `docker-compose.yml` is what turns Wings off.

"Off" means no Fedora and no ActiveFedora storage. It does **not** mean the `Wings` constant is
gone: `Object.const_defined?("Wings")` is still true, and Hyrax branches on exactly that in places,
so those branches run and then fail on a resource that never came from Fedora. Overriding the branch
is the fix, not trying to undefine the constant.

Development runs in Docker via [stack_car](https://github.com/notch8/stack_car). Run everything from
the Knapsack root, **never** from inside `hyrax-webapp/`.

`.env.development` holds your machine-specific settings and is gitignored, so it never leaves your
checkout. Any `sc` command writes it from a template if it is missing, so there is nothing to create
by hand. It is also where compose overrides belong: name every file you want in `COMPOSE_FILE` and
`sc up` picks them up, with no `-f` flags to remember.

```bash
# .env.development
WEB_PORT=3000:80   # if you are not using dory

COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml
```

Setting `COMPOSE_FILE` replaces the default list, so `docker-compose.yml` and the implicit
`docker-compose.override.yml` have to be named explicitly if you want them.

```bash
gem install stack_car
sc proxy cert && sc proxy up   # once per stack_car version
sc build
sc up
sc sh                          # shell into the web container
```

By default, the app is then at `https://admin-utk-knapsack.localhost.direct/`, and a tenant at
`https://{tenant}-utk-knapsack.localhost.direct/`. The `utk-knapsack` half is `APP_NAME`, which
stack_car derives from the directory name.

Inside the container the Knapsack root is `/app/samvera` and Hyku is `/app/samvera/hyrax-webapp`.
`docker-compose.yml` bind-mounts `.:/app/samvera` and sets `BUNDLE_LOCAL__HYKU_KNAPSACK=/app/samvera`
so the local Knapsack is used instead of the released gem.

`docker-compose.override.yml` parks `web` and `worker` on `sleep infinity`, mounts `../gems/` for
working on checked-out gems. Start Rails yourself from `sc sh`.

### Compose overrides

`docker-compose.override.yml` is **local and personal**, gitignored, not committed, and no two
developers' copies need to match. Name it in `COMPOSE_FILE` to use it. What people put there:

```yaml
services:
  web: &override
    command: sleep infinity
    volumes:
      - <your local gem checkouts>:/app/samvera/hyrax-webapp/gems
    environment:
      - HYRAX_FLEXIBLE=true
  worker: *override
```

- **`command: sleep infinity`**, brings the container up idle so the Rails server is started by
  hand. Worth it because `docker restart` then does not kill your server and you control reloads;
  the cost is that nothing serves until you start it. Omit it and the image's own `bin/web` runs.
- **A gems volume**, mount wherever you keep local gem checkouts, so the bundle can point at gem
  source you are editing (via `bundler.d/`, never the `Gemfile`). The path is entirely your choice;
  only the container side (`/app/samvera/hyrax-webapp/gems`) is fixed.
- **`HYRAX_FLEXIBLE=true`** is no longer needed here; the tracked `docker-compose.yml` sets it in the
  shared `x-app` block, so everyone gets it. Kept in older personal overrides harmlessly. It turns on
  flexible (M3) metadata, and UTK's work types ship no static
  schema YAML, so a non-flexible boot dies with `Hyrax::SchemaLoader::UndefinedSchemaError`.

### Running the app

```bash
docker compose exec -d web bash -c "cd /app/samvera/hyrax-webapp && rm -f tmp/pids/server.pid && bundle exec rails server -b 0.0.0.0 -p 3000 >> log/dev-server.log 2>&1"
```

Then `https://admin-{$APP_NAME}.localhost.direct/`, always that hostname, never `localhost:3000` or
the container IP. Indexed thumbnail URLs are absolute and built from the tenant cname, so only the
Traefik hostname resolves them; the others render the page with broken images and can land you on
the wrong tenant.

HTTP basic auth (`ApplicationController#authenticate_if_needed`) kicks in for hidden and staging
tenants, never in test. Defaults `samvera:hyku`, overridable with `HYKU_BASIC_AUTH_USER` /
`HYKU_BASIC_AUTH_PASSWORD`.

**Dev serves precompiled assets.** An SCSS or JS change is invisible until assets are recompiled
*and* the app reloads: the running process caches the old manifest. Do both without killing the
server:

```bash
docker compose exec web bash -c "cd /app/samvera/hyrax-webapp && RAILS_ENV=development bundle exec rake assets:precompile && touch tmp/restart.txt"
```

Puma's `tmp_restart` plugin (`hyrax-webapp/config/puma.rb`) picks up `tmp/restart.txt` and reloads in
place. ERB and Ruby edits need no restart; only assets do.

**Background jobs need the worker running.** `HYRAX_ACTIVE_JOB_QUEUE=good_job` plus
`execution_mode = :external` in `hyrax-webapp/config/initializers/good_job.rb` means nothing runs
in-process, jobs only move while `bundle exec good_job` is up in the worker container. Check
`GoodJob::Process.count` before concluding a queue is stuck, and never start Sidekiq here.

### Seeding a tenant with production data

A fresh stack has no tenants. One command gives you one that mirrors production:

```bash
docker compose exec web bash -lc 'cd /app/samvera/hyrax-webapp && bundle exec rake "utk:seed_local[dev]"'
```

It creates admin@example.com (superadmin, password `testing123`, the account the bundle's records
name), the tenant (`dev` when no name is given), the M3 profile, production's
theme, logo, favicon, content blocks, feature flags and URI labels, and then about a dozen public
works of every type with their collections, branding and files. Production ids are kept, so
`/concern/books/<id>` is the same work locally and in production. Derivatives are left to the
worker, so start it first. Running the command again adds nothing.

The bundle (about 32 MB, `utk-seed-2026-11-10.tar.gz`) is a public Google Drive file named by
`HykuKnapsack::LocalSeed::BUNDLE_URL`, checked against `BUNDLE_SHA256`; it downloads without
credentials and is cached in `tmp/seed/<sha256>`, so a new bundle is fetched when the constants
change. The task refuses to run in
production and never runs on its own.

## Troubleshooting

**`initialize_app` exits 11 on `sc up`.** Everything else comes up healthy and the stack stops with
`service "initialize_app" didn't complete successfully: exit 11`. 11 is bundler's exit code, and it
generally means the bundle inside the container is behind the Gemfile. Restarting the app containers
is usually enough:

```bash
docker compose restart web worker
```

If it comes back, install the bundle by hand. This is also what fixes
`The git source https://github.com/notch8/willow_sword.git is not yet checked out`:

```bash
sc sh
cd /app/samvera && bundle install
```

**A tenant 500s with `RSolr::Error::Http - 404 Not Found`.** Usually its collection is still
registered in ZooKeeper while the core is gone from disk, not that Solr is down. Diff the
Collections API `LIST` against `ls /var/solr/data` in the solr container to confirm. `CLUSTERSTATUS`
reports the replica `down` on a live node, and `RELOAD` returns `status: 0` while doing nothing,
because there is no loaded core to reload.

The cause is ZooKeeper and the data volume drifting apart: on startup Solr finds each core's
`coreNodeName` missing from cluster state, takes `ZkController`'s "ignore the exception if the
replica was deleted" branch, and removes the core directory. It sweeps alphabetically, so a restart
cut short leaves a contiguous surviving tail.

To recover, delete any alias covering the collections, `DELETE` the phantoms, then `CREATE` each
tenant collection under the name already in its `solr_endpoint.collection` with
`collection.configName=$SOLR_CONFIGSET_NAME&numShards=1&replicationFactor=$SOLR_COLLECTION_REPLICAS`
(both set in the web pod; production keeps 3 replicas, one per Solr node), restore the alias, and reindex:

```bash
bundle exec rake index_admin_sets index_collections index_works index_file_sets
```

`lib/tasks/index.rake` loops every account and skips `search`. Recreating by the existing name means
no `Account` row changes, and Postgres carries the data back since the index is derived. Verify with
`Valkyrie::Persistence::Postgres::ORM::Resource.count` per tenant, not against a page that renders.

**`hyrax-webapp` is always dirty.** Booting the app re-resolves the local Knapsack and rewrites its
pin in `hyrax-webapp/Gemfile.lock` (`hyku_knapsack (0.0.1)` becomes the real version, plus the
revision SHA). `db:migrate` rewrites `hyrax-webapp/db/schema.rb` the same way. Both are local
artifacts, not dependency changes.

To stop the `Gemfile.lock` one showing up:

```bash
cd hyrax-webapp && git update-index --skip-worktree Gemfile.lock   # undo: --no-skip-worktree
```

It is local only, so each developer sets it themselves, and it hides nothing else, intentional Hyku
edits still show. `git submodule update --remote` may refuse to overwrite the file while the flag is
set; clear it first. Prefer this over `.gitmodules` `ignore = dirty`, which hides every Hyku edit
including the upstream contributions this repo expects you to make.

**A tenant 404s and the config looks right.** Traefik routes on the labels baked into the running
container, which can disagree with the current `.env` if the containers predate it. Check what is
actually routed:

```bash
docker inspect $(docker compose ps -q web) --format '{{json .Config.Labels}}' | python3 -m json.tool | grep -i hostregexp
```

If the rule ends `-utk-knapsack.localhost.direct` while `HYKU_DEFAULT_HOST` says `-hyku`, an account
named for the latter never matches. Either recreate the containers so the labels pick up `APP_NAME`,
or name the tenant to match what is routed. A styled Rails 404 means Traefik routed and no account
matched the host; a plain-text `404 page not found` is Traefik's own and means no route at all.

Plain `docker compose up` routes the wrong hostnames: with no `APP_NAME` in the shell it reads
`APP_NAME=hyku` from Hyku's `.env`, so the labels match `*-hyku.localhost.direct` and every UTK
hostname gets Traefik's 404. Use `sc up`, or `APP_NAME=utk-knapsack docker compose up -d`.

## Migrations

`initialize_app` runs `bin/db-migrate-seed.sh` on `sc up`, which creates, migrates, and seeds the
development database only when migrations are pending. To run them yourself, from `sc sh`:

```bash
cd /app/samvera/hyrax-webapp
bundle exec rails db:migrate
```

Rake tasks are the exception to the run-from-the-root rule: they need `Rails.root`, and
`bin/rails db:migrate` from `/app/samvera` fails with `Unrecognized command`. Most migrations are
Hyku's; the Knapsack's own `db/migrate` is picked up by the same command.

## Tests and lint

The test database is separate from development and nothing creates it for you. Once, from `sc sh`:

```bash
cd /app/samvera/hyrax-webapp
RAILS_ENV=test bundle exec rails db:create db:migrate
```

Without it every spec dies in `rails_helper.rb` at `maintain_test_schema!` with
`database "hyku_test" does not exist`. Note that `db:migrate` rewrites `hyrax-webapp/db/schema.rb`,
which shows up as a dirty submodule.

Re-run the same command when a Knapsack migration lands, or specs touching the new table fail with
`PG::UndefinedTable` while the rest of the suite stays green.

Then, from the Knapsack root (`/app/samvera`), not the submodule:

```bash
bundle exec rspec                                   # all Knapsack specs
bundle exec rspec spec/initializers/hyrax_spec.rb:6 # a single example
bundle exec rubocop --parallel
```

`.rubocop.yml` inherits `bixby` and excludes `hyrax-webapp/**/*`; the submodule polices itself.

## Development

### Overrides

Before overriding anything, decide whether the change is really a Hyku bug or feature. If it is,
branch inside `hyrax-webapp/` and contribute it upstream, because that is the point of this structure. Only
UTK-specific behavior belongs here.

Any file with `_decorator.rb` in `app/` or `lib/` is loaded automatically, along with the classes in
`app/`. Prefer a decorator over copying a whole file. See the upstream notes on
[decorators and overrides](https://github.com/samvera-labs/hyku_knapsack/wiki/Decorators-and-Overrides).

Theme files (views, CSS, images) can be added here as well; `lib/hyku_knapsack/engine.rb` is where
the view path, translation, initializer, and asset precedence is set up.

### Gems

Do not add gems to the `Gemfile` or the gemspec. The Knapsack `Gemfile` reads Hyku's, so adding a gem
here mutates Hyku's bundle and risks pushing install-specific dependencies upstream. Add gems to
[`bundler.d/example.rb`](./bundler.d/example.rb) instead, via
[bundler-inject](https://github.com/kbrock/bundler-inject) (`gem`, `override_gem`, `ensure_gem`).

### Generating a work type

```bash
bundle exec rails generate hyku_knapsack:work_resource WorkType
bundle exec rails generate hyku_knapsack:work_resource WorkType --flexible  # skips static schema YAML
```

Use this generator, **not** `hyrax:work_resource`: it writes every file with a `../` prefix so the
output lands in the Knapsack instead of the submodule.

### Comparing against upstream

`bin/knapsacker` lists what differs between two checkouts, prefixing each file `=` (identical),
`+` (unique to yours), or `Δ` (modified):

```bash
bin/knapsacker -y . -u ./hyrax-webapp
```

## Keeping up to date

Move the Hyku submodule to the HEAD of its remote's default branch, `.gitmodules` names no branch,
so `git submodule set-branch` is what pins it to something else:

```bash
git submodule update --remote
```

Pull in fixes from the upstream Knapsack:

```bash
git fetch prime && git merge prime/main
```

## Merge strategy

This repo uses **merge commits only** (no squash-merge). Squash-merging can silently roll back the `hyrax-webapp` submodule pointer when a PR contains multiple commits. This happened on hykuup_knapsack PR #758, where a squash-merge reversed a security fix without anyone noticing.

GitHub repo settings have "Allow squash merging" disabled. If you want a clean history, squash your commits locally before merging (`git rebase -i`).

## CI

`.github/workflows/build-test-lint.yaml` delegates to the reusable `notch8/actions` workflows for
build, test, lint and reporting. When it passes on a push to `main` or `production`,
`.github/workflows/deploy.yaml` (Deploy) deploys the commit it tested (see [Deploying](#deploying));
its run name carries that commit's SHA, since GitHub labels the run with `main`'s HEAD.
`workflow_dispatch` on Deploy is for ad-hoc and rollback deploys.

## Deploying

Procedure (promotion, verification, publishing, rollback) is the playbook's `knapsack-release`
skill; install it with [`bin/install-skills`](https://github.com/notch8/playbook/blob/main/bin/install-skills)
from [notch8/playbook](https://github.com/notch8/playbook). UTK specifics:

| Branch | Environment | kubectl context | Namespace |
| --- | --- | --- | --- |
| `main` | dev | `utk-staging` | `utk-knapsack-dev` |
| `staging` | staging | `utk-staging` | `utk-knapsack-staging` |
| `production` | production | utk-production cluster (production environment's `KUBECONFIG_FILE`) | `utk-knapsack-production` |

- `utk-hyku-production` on `r2-besties` and `utk-hyku-{friends,staging}` belong to the legacy
  utk-hyku app being migrated from. Nothing here deploys to them.
- A push to any of those branches deploys automatically: once Build Test Lint passes, the Deploy
  workflow deploys that commit. Its run name shows the branch, e.g.
  `Deploy (production -> production)`; dispatch it by hand for ad-hoc and rollback deploys.
- Promotion is `main` -> `staging` -> `production` by merge-commit PR only, never squash.
  UTK launched on 2026-12-01; before that, `main` was fast-forwarded straight to `production`
  (#358).
- Production window: Wednesdays 12-2pm Eastern (9-11am Pacific), never Friday, until the client
  asks for another. Merging the `staging` -> `production` PR is the deploy, so merge it inside the
  window.
- Release tags are UTK's own `v1.x` line, not Hyku's. Each release draft's
  footer records the pinned Hyku version and SHA.
- Production deploys wait for approval from `@notch8/hyku-knapsack-owners` on the `production`
  environment.
- Announcement channel: **#n8-utk**, the client's channel, so write for the client there: what
  they will notice, no PR numbers or internals. Post "deploying now" before merging the
  production promotion, and the release link with a short summary once it is published.
  Internal discussion stays in #dev-utk.

#### Weekly cadence

| When | What |
| --- | --- |
| Monday, when Hyku has released | Dependabot opens the `hyrax-webapp` bump. Read its Hyku Bump Report, add any knapsack changes it needs to the same PR, merge, and check that dev deploys. |
| Monday by end of day | Merge the `main` -> `staging` promotion PR. |
| Monday to Wednesday morning | QA on staging: the smoke checks in the playbook's [knapsack release onboarding](https://github.com/notch8/playbook/blob/main/devops/deployments/knapsack-release-onboarding.md#7-your-week), plus whatever this week's changes touched. The client can review on staging too. |
| Wednesday 12-2pm ET | Announce in #n8-utk, promote `staging` -> `production` with `/knapsack-release`, verify, publish the release, post it. |
| Any day | Merge the auto-merger's merge-down PRs. Hotfixes follow the skill's Hotfix section. |

## License

Available as open source under the terms of the [Apache 2.0](https://opensource.org/license/apache-2-0/) license.
