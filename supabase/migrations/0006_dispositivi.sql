-- Controlli dei dispositivi in palestra (Shelly, tablet, tornello) raccolti ogni minuto da ipa-collect.
alter table ipamonitor.controlli drop constraint if exists controlli_tipo_check;
alter table ipamonitor.controlli add constraint controlli_tipo_check
  check (tipo in ('sito', 'supabase', 'funzioni', 'github', 'metriche', 'dispositivo'));
