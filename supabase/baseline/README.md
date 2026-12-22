# Rebuilding the database

The migrations alone cannot build the database. Some objects were made in the Supabase dashboard and never got a
migration. This folder holds what is missing, so that an empty database can be built from this repository.

Nothing here changes the live project. Its migration history stays as it is.

| File | Purpose |
| --- | --- |
| `dashboard-objects.sql` | The objects that exist live and in no migration |
| `introspect.sql` | A read-only query that describes every object and gives it a fingerprint. It reads no rows of people |
| `live-20261222175428.txt` | The fingerprints of the live project at that migration version |
| `../../tools/rebuild-database.mjs` | Applies everything in the right order |

## Rebuild

Use a new, empty Supabase project. Leave its option for automatic row level security off, because
`dashboard-objects.sql` creates it. The tool stops when the database already holds tables.

```sh
DATABASE_URL=postgres://... node tools/rebuild-database.mjs
```

Afterwards:

1. Deploy the edge functions in `supabase/functions` and set their secrets.
2. Mark the migrations as applied before you use `supabase db push` on that project. The tool does not write the
   migration history.
3. Restore the data from a backup. The rebuild makes the schema and the shared catalogue, no accounts.

## Order

All migrations run by name, with two exceptions:

- `015_movement_library_seed.sql` runs after 019. It was generated again later and needs columns from 016 to 019 and
  from `dashboard-objects.sql`.
- `049_nutrient_evidence_unit_hardening.sql` is left out. It was never applied to the live project, although it lies
  between migrations that were. Do not apply it. It accepts fewer units than the live project does and refuses kJ, NE,
  % and mg/kg. A meal that contains one of them would be refused, and installed apps file a refused meal away. The meal
  function also checks the units before the trigger of 049 could correct them.

## The proof

`tests/server-database.test.ts` builds a throwaway Postgres with `tests/fixtures/supabase-platform.sql` in place of the
Supabase platform, runs `introspect.sql` on it and compares every fingerprint with the live list. `npm test` runs it
when Postgres is installed. The test names each object that may differ, with the reason.

When a schema change is live, run `introspect.sql` there and replace the list, together with the version in its name and
in the test.

## Accounts

Migrations 040 and 050 contain rules for single accounts. In a new project those accounts do not exist, and the rules
have no effect. No other file may repeat an account id.
