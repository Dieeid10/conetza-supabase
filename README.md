# conetza-supabase

Base de datos de Conetza: migraciones, `seed.sql`, tests pgTAP y configuración local de la CLI.
Specs y diseño en el repo [Conetza](https://github.com/Dieeid10/Conetza).

**Este repo se clona en una carpeta llamada `supabase/`**, dentro de la carpeta de Conetza:
la CLI busca `supabase/config.jsonc` subiendo desde el directorio actual, así que encuentra la
configuración desde la carpeta padre. El CI hace lo mismo (`actions/checkout` con `path: supabase`).

```bash
npm install                                  # instala la CLI de Supabase (devDependency)
npx supabase login                           # una sola vez
npx supabase link --project-ref <id>         # una sola vez: conecta con el proyecto remoto
```

## Flujo de una migración

No hace falta Docker: los tests pgTAP corren en el CI de cada PR, sobre una base descartable.

1. Migración en `migrations/` y tests en `tests/`, en un branch → PR.
2. CI en verde → merge.
3. Aplicarla al proyecto remoto, siempre desde `main`:

```bash
git switch main && git pull
npx supabase db push --remote --dry-run               # muestra qué aplicaría, sin tocar nada
npx supabase db push --remote                # la aplica y la registra
```

El esquema no se cambia desde el dashboard, y una migración ya aplicada no se edita: se corrige con una nueva.

### Opcional: base local (necesita Docker)

```bash
npx supabase db start                        # solo Postgres (1 contenedor)
npx supabase db reset                        # recrea el esquema y corre seed.sql
npx supabase test db                         # tests pgTAP
```

---

# Supabase

This directory holds the local configuration for your Supabase project, along with the migrations, functions, and seed data you add over time. Commit it to version control, but leave out local CLI state such as `.temp/` and any file with secrets, like `functions/.env`.

Run `supabase --help` to see what the CLI can do, or read the [local development guide](https://supabase.com/docs/guides/local-development).

[Supabase](https://supabase.com) is an open source Postgres development platform.
