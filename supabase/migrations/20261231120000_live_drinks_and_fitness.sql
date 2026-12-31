-- An open app hears of drinks, of the bottles and the goal behind them, and of fitness results from another device.
-- The website listens to whatever is published here, so it hears them from this moment on too, except the goal, which it reads
-- only when it starts.
--
-- THE TRAP: orbit_shoes, orbit_segments, orbit_posters and orbit_inductions must not be published yet.
-- iPhone builds 402 to 484 ask for 36 or 37 tables by name in one channel. The server refuses all of them while a single one is missing
-- here, so those builds hear nothing at all. With the last missing one published they would all begin to listen at once, with
-- code that has never run and that nobody can repair in an installed app. Later builds ask for the whole schema and need none of
-- the four. Publish them only when the minimum build is past the old ones. tests/live-tables.test.ts watches over this.
do $$
declare t text;
begin
  foreach t in array array['hydration_events', 'hydration_presets', 'hydration_preferences', 'fitness_evidence'] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;
