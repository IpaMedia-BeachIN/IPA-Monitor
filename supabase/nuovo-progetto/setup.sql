-- IPA Monitor: impianto completo nel progetto IpaMedia 'IPA Monitor' (ilhwlehvaciednblxpku).
-- Da eseguire una volta nel SQL Editor. Poi: segreto Vault ipamonitor_cron_secret e funzione ipa-collect.
create extension if not exists pg_net;

-- ===== 0001_ipamonitor.sql
-- IPA Monitor: schema `ipamonitor` nel progetto Supabase "Demo IPA" (exchjppslwhbnbzuhfqs).
-- Il collettore (Edge Function `ipa-collect`) scrive i controlli; il cruscotto li legge.
-- Lettura consentita solo agli utenti elencati in ipamonitor.utenti (riempita a mano, non nel repo).

create schema if not exists ipamonitor;

create table if not exists ipamonitor.app (
  id            text primary key,          -- es. 'gymin', 'beachin'
  nome          text not null,
  repo          text,                      -- owner/nome su GitHub
  supabase_ref  text,                      -- progetto Supabase Cloud
  attiva        boolean not null default true
);

create table if not exists ipamonitor.siti (
  id      bigint generated always as identity primary key,
  app_id  text not null references ipamonitor.app(id) on delete cascade,
  nome    text not null,                   -- es. 'GitHub Pages'
  url     text not null unique
);

create table if not exists ipamonitor.controlli (
  id          bigint generated always as identity primary key,
  creato_il   timestamptz not null default now(),
  app_id      text references ipamonitor.app(id) on delete cascade,
  tipo        text not null check (tipo in ('sito', 'supabase', 'funzioni', 'github', 'metriche')),
  oggetto     text not null,               -- url, servizio, workflow, nome vista...
  ok          boolean not null,
  latenza_ms  integer,
  dati        jsonb
);
create index if not exists idx_controlli_ultimo on ipamonitor.controlli (app_id, tipo, oggetto, creato_il desc);
create index if not exists idx_controlli_data on ipamonitor.controlli (creato_il);

create table if not exists ipamonitor.utenti (
  email text primary key
);

-- Ultimo controllo per ogni (app, tipo, oggetto)
create or replace view ipamonitor.ultimo_stato with (security_invoker = true) as
select distinct on (app_id, tipo, oggetto) *
from ipamonitor.controlli
order by app_id, tipo, oggetto, creato_il desc;

create or replace function ipamonitor.autorizzato() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from ipamonitor.utenti where email = (auth.jwt() ->> 'email'));
$$;

alter table ipamonitor.app       enable row level security;
alter table ipamonitor.siti      enable row level security;
alter table ipamonitor.controlli enable row level security;
alter table ipamonitor.utenti    enable row level security;

create policy lettura on ipamonitor.app       for select to authenticated using (ipamonitor.autorizzato());
create policy lettura on ipamonitor.siti      for select to authenticated using (ipamonitor.autorizzato());
create policy lettura on ipamonitor.controlli for select to authenticated using (ipamonitor.autorizzato());

revoke all on schema ipamonitor from public, anon;
revoke all on all tables in schema ipamonitor from public, anon, authenticated;
revoke all on function ipamonitor.autorizzato() from public, anon;
grant usage on schema ipamonitor to authenticated;
grant select on ipamonitor.app, ipamonitor.siti, ipamonitor.controlli, ipamonitor.ultimo_stato to authenticated;
grant execute on function ipamonitor.autorizzato() to authenticated;

insert into ipamonitor.app (id, nome, repo, supabase_ref) values
  ('gymin',   'GymIN',   'loriscuba/GymIN',   'aprufgirtymgadzmzjbk'),
  ('beachin', 'BeachIn', 'loriscuba/BeachIn', 'exchjppslwhbnbzuhfqs')
on conflict (id) do nothing;

insert into ipamonitor.siti (app_id, nome, url) values
  ('beachin', 'GitHub Pages',     'https://loriscuba.github.io/BeachIn/'),
  ('beachin', 'Cloudflare Pages', 'https://beachin.pages.dev/')
on conflict (url) do nothing;

-- Pianificazione: raccolta ogni 10 minuti, pulizia dei controlli oltre 30 giorni.
-- Il segreto condiviso con la funzione sta nel Vault (`ipamonitor_cron_secret`), creato a parte.
create extension if not exists pg_cron;

select cron.schedule('ipamonitor-raccolta', '*/10 * * * *', $cron$
  select net.http_post(
    url     := 'https://ilhwlehvaciednblxpku.supabase.co/functions/v1/ipa-collect',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ipamonitor_cron_secret')),
    body    := '{}'::jsonb,
    timeout_milliseconds := 30000);
$cron$);

select cron.schedule('ipamonitor-pulizia', '15 3 * * *',
  $cron$ delete from ipamonitor.controlli where creato_il < now() - interval '30 days' $cron$);

-- ===== 0002_connessioni.sql
-- Utenti online: il collettore, lanciato ogni minuto con {"solo":"utenti"}, copia qui le viste utenti delle app
-- (GymIN monitor.utenti via monitor_ro, BeachIn beachin.monitor_utenti). Una riga per utente/dispositivo.
-- Online = ultima_attivita negli ultimi 3 minuti (le app mandano un segnale al minuto a pagina visibile).

create table if not exists ipamonitor.connessioni (
  app_id           text not null references ipamonitor.app(id) on delete cascade,
  chiave           text not null,          -- id utente Auth (GymIN) o id dispositivo (BeachIn)
  nome             text,                   -- email staff, utente demo o 'visitatore'
  ruolo            text,                   -- 'staff' o area dell'app (gestionale, comandapp, adminapp, menu, sito)
  ultimo_login     timestamptz,
  ultima_attivita  timestamptz,
  letto_il         timestamptz not null default now(),
  primary key (app_id, chiave)
);

alter table ipamonitor.connessioni enable row level security;
create policy lettura on ipamonitor.connessioni for select to authenticated using (ipamonitor.autorizzato());
revoke all on ipamonitor.connessioni from public, anon, authenticated;
grant select on ipamonitor.connessioni to authenticated;

select cron.schedule('ipamonitor-utenti', '* * * * *', $cron$
  select net.http_post(
    url     := 'https://ilhwlehvaciednblxpku.supabase.co/functions/v1/ipa-collect',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ipamonitor_cron_secret')),
    body    := '{"solo":"utenti"}'::jsonb,
    timeout_milliseconds := 20000);
$cron$);

-- ===== 0003_notifiche.sql
-- Notifiche push delle criticità sull'app IPA Monitor installata (Web Push, standard del browser).
-- Le chiavi VAPID le crea il collettore al primo avvio: la privata in Vault ('ipamonitor_vapid'),
-- la pubblica in ipamonitor.impostazioni, letta dall'app per iscriversi.

create table if not exists ipamonitor.impostazioni (
  chiave text primary key,
  valore text not null
);

-- Un dispositivo iscritto alle notifiche. benvenuto_il null = notifica di prova ancora da mandare.
create table if not exists ipamonitor.iscrizioni_push (
  endpoint      text primary key,
  p256dh        text not null,
  auth          text not null,
  email         text not null default (auth.jwt() ->> 'email'),
  dispositivo   text,
  creato_il     timestamptz not null default now(),
  benvenuto_il  timestamptz
);

-- Criticità aperte: un controllo KO per due raccolte di fila genera la notifica, il ritorno a OK la chiude.
create table if not exists ipamonitor.avvisi (
  app_id       text not null,
  tipo         text not null,
  oggetto      text not null,
  aperto_il    timestamptz not null default now(),
  notificato   boolean not null default false,
  primary key (app_id, tipo, oggetto)
);

alter table ipamonitor.impostazioni    enable row level security;
alter table ipamonitor.iscrizioni_push enable row level security;
alter table ipamonitor.avvisi          enable row level security;

create policy lettura on ipamonitor.impostazioni for select to authenticated using (ipamonitor.autorizzato());
create policy lettura on ipamonitor.avvisi       for select to authenticated using (ipamonitor.autorizzato());
create policy proprie on ipamonitor.iscrizioni_push for all to authenticated
  using (ipamonitor.autorizzato() and email = auth.jwt() ->> 'email')
  with check (ipamonitor.autorizzato() and email = auth.jwt() ->> 'email');

revoke all on ipamonitor.impostazioni, ipamonitor.iscrizioni_push, ipamonitor.avvisi from public, anon, authenticated;
grant select on ipamonitor.impostazioni, ipamonitor.avvisi to authenticated;
grant select, insert, update, delete on ipamonitor.iscrizioni_push to authenticated;

-- ===== 0004_link.sql
-- 0004: link utili per progetto (hosting, deploy, pannelli esterni) mostrati nella pagina Monitoring.
-- GitHub, Supabase Cloud e siti controllati sono ricavati dall'app: qui solo quello che non si può dedurre.
create table if not exists ipamonitor.link (
  id      bigint generated always as identity primary key,
  app_id  text not null references ipamonitor.app(id) on delete cascade,
  gruppo  text not null,                   -- es. 'Hosting e deploy'
  nome    text not null,
  url     text not null,
  ordine  int not null default 0,
  unique (app_id, url)
);

alter table ipamonitor.link enable row level security;
create policy lettura on ipamonitor.link for select to authenticated using (ipamonitor.autorizzato());
revoke all on ipamonitor.link from public, anon;
grant select on ipamonitor.link to authenticated;

insert into ipamonitor.link (app_id, gruppo, nome, url, ordine) values
  ('beachin', 'Hosting e deploy', 'Produzione (VM Oracle)',          'https://158-178-144-127.sslip.io',                                   10),
  ('beachin', 'Hosting e deploy', 'API Supabase produzione',         'https://api-141-148-241-169.sslip.io',                               20),
  ('beachin', 'Hosting e deploy', 'Cloudflare Pages',                'https://dash.cloudflare.com/?to=/:account/pages/view/beachin',       30),
  ('beachin', 'Hosting e deploy', 'Workflow Deploy produzione',      'https://github.com/loriscuba/BeachIn/actions/workflows/deploy.yml',  40),
  ('beachin', 'Hosting e deploy', 'Workflow Rollback',               'https://github.com/loriscuba/BeachIn/actions/workflows/rollback.yml', 50),
  ('beachin', 'Hosting e deploy', 'Vercel (anteprime branch)',       'https://vercel.com/dashboard',                                       60),
  ('beachin', 'Hosting e deploy', 'Oracle Cloud',                    'https://cloud.oracle.com/compute/instances',                         70),
  ('gymin',   'Hosting e deploy', 'Workflow Backup DB',              'https://github.com/loriscuba/GymIN/actions/workflows/backup-db.yml', 10),
  ('gymin',   'Hosting e deploy', 'Workflow Test deploy',            'https://github.com/loriscuba/GymIN/actions/workflows/test-deploy.yml', 20),
  ('gymin',   'Hosting e deploy', 'Oracle Cloud',                    'https://cloud.oracle.com/compute/instances',                         30)
on conflict (app_id, url) do nothing;

-- ===== 0005_nuovi_puntamenti.sql
-- Nuovi puntamenti dopo il passaggio alle organizzazioni IpaMedia (dicembre 2026).
-- Solo dati di configurazione dello schema ipamonitor.

update ipamonitor.app set repo = 'IpaMedia-BeachIN/BeachIn' where id = 'beachin';
update ipamonitor.app set repo = 'IpaMedia-GymIN/GymIN' where id = 'gymin';
insert into ipamonitor.app (id, nome, repo, attiva, supabase_ref)
values ('nestin', 'NestIN', 'IpaMedia-NestIN/NestIN', true, 'nemjmipsxwgjsbydjwlx')
on conflict (id) do update set repo = excluded.repo, supabase_ref = excluded.supabase_ref, attiva = true;

-- Siti: i vecchi indirizzi loriscuba.github.io rispondono 404.
update ipamonitor.siti set url = 'https://ipamedia-beachin.github.io/BeachIn/'
  where app_id = 'beachin' and url = 'https://loriscuba.github.io/BeachIn/';
update ipamonitor.siti set url = 'https://ipamedia-gymin.github.io/GymIN/'
  where app_id = 'gymin' and url = 'https://loriscuba.github.io/GymIN/';
insert into ipamonitor.siti (app_id, nome, url)
select v.* from (values
  ('gymin',   'Dominio',                'https://gymin.ipamedia.it/'),
  ('nestin',  'NestIN (gestionale)',    'https://nestin.ipamedia.it/'),
  ('nestin',  'NestApp (famiglie)',     'https://nestapp.ipamedia.it/')
) v(app_id, nome, url)
where not exists (select 1 from ipamonitor.siti s where s.url = v.url);

-- Link: repository spostati nelle organizzazioni.
update ipamonitor.link set url = replace(url, 'github.com/loriscuba/BeachIn/', 'github.com/IpaMedia-BeachIN/BeachIn/')
  where url like 'https://github.com/loriscuba/BeachIn/%';
update ipamonitor.link set url = replace(url, 'github.com/loriscuba/GymIN/', 'github.com/IpaMedia-GymIN/GymIN/')
  where url like 'https://github.com/loriscuba/GymIN/%';
insert into ipamonitor.link (app_id, gruppo, nome, url, ordine)
select v.* from (values
  ('gymin',  'Hosting e deploy', 'Cloudflare Pages',     'https://dash.cloudflare.com/?to=/:account/pages/view/gymin', 40),
  ('nestin', 'Hosting e deploy', 'Workflow Pubblica',    'https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/pages.yml', 10),
  ('nestin', 'Hosting e deploy', 'Workflow Backup DB',   'https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/backup-db.yml', 20),
  ('nestin', 'Hosting e deploy', 'Workflow Migrazioni',  'https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/migrate-db.yml', 30)
) v(app_id, gruppo, nome, url, ordine)
where not exists (select 1 from ipamonitor.link l where l.url = v.url);

-- La VM Oracle di BeachIn non esiste più.
delete from ipamonitor.siti where url = 'https://158-178-144-127.sslip.io/';
delete from ipamonitor.link where app_id = 'beachin'
  and url in ('https://158-178-144-127.sslip.io', 'https://api-141-148-241-169.sslip.io', 'https://cloud.oracle.com/compute/instances');

-- GymIN: nuovo progetto Supabase e sito solo su Cloudflare (gymin.ipamedia.it).
update ipamonitor.app set supabase_ref = 'mgocjnbrfxpvtdakmvxs' where id = 'gymin';
delete from ipamonitor.siti where url = 'https://ipamedia-gymin.github.io/GymIN/';

-- ===== Dati copiati da Demo IPA il 2026-12-27
delete from ipamonitor.siti; delete from ipamonitor.link; delete from ipamonitor.app;
insert into ipamonitor.app select * from jsonb_populate_recordset(null::ipamonitor.app, '[{"id": "beachin", "nome": "BeachIn", "repo": "IpaMedia-BeachIN/BeachIn", "attiva": true, "supabase_ref": "exchjppslwhbnbzuhfqs"}, {"id": "nestin", "nome": "NestIN", "repo": "IpaMedia-NestIN/NestIN", "attiva": true, "supabase_ref": "nemjmipsxwgjsbydjwlx"}, {"id": "gymin", "nome": "GymIN", "repo": "IpaMedia-GymIN/GymIN", "attiva": true, "supabase_ref": "mgocjnbrfxpvtdakmvxs"}]');
insert into ipamonitor.siti select * from jsonb_populate_recordset(null::ipamonitor.siti, '[{"id": 2, "url": "https://beachin.pages.dev/", "nome": "Cloudflare Pages", "app_id": "beachin"}, {"id": 1, "url": "https://ipamedia-beachin.github.io/BeachIn/", "nome": "GitHub Pages", "app_id": "beachin"}, {"id": 6, "url": "https://nestin.ipamedia.it/", "nome": "NestIN (gestionale)", "app_id": "nestin"}, {"id": 7, "url": "https://nestapp.ipamedia.it/", "nome": "NestApp (famiglie)", "app_id": "nestin"}, {"id": 8, "url": "https://gymin.ipamedia.it/", "nome": "Dominio", "app_id": "gymin"}]');
insert into ipamonitor.link select * from jsonb_populate_recordset(null::ipamonitor.link, '[{"id": 3, "url": "https://dash.cloudflare.com/?to=/:account/pages/view/beachin", "nome": "Cloudflare Pages", "app_id": "beachin", "gruppo": "Hosting e deploy", "ordine": 30}, {"id": 6, "url": "https://vercel.com/dashboard", "nome": "Vercel (anteprime branch)", "app_id": "beachin", "gruppo": "Hosting e deploy", "ordine": 60}, {"id": 4, "url": "https://github.com/IpaMedia-BeachIN/BeachIn/actions/workflows/deploy.yml", "nome": "Workflow Deploy produzione", "app_id": "beachin", "gruppo": "Hosting e deploy", "ordine": 40}, {"id": 5, "url": "https://github.com/IpaMedia-BeachIN/BeachIn/actions/workflows/rollback.yml", "nome": "Workflow Rollback", "app_id": "beachin", "gruppo": "Hosting e deploy", "ordine": 50}, {"id": 8, "url": "https://github.com/IpaMedia-GymIN/GymIN/actions/workflows/backup-db.yml", "nome": "Workflow Backup DB", "app_id": "gymin", "gruppo": "Hosting e deploy", "ordine": 10}, {"id": 9, "url": "https://github.com/IpaMedia-GymIN/GymIN/actions/workflows/test-deploy.yml", "nome": "Workflow Test deploy", "app_id": "gymin", "gruppo": "Hosting e deploy", "ordine": 20}, {"id": 12, "url": "https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/pages.yml", "nome": "Workflow Pubblica", "app_id": "nestin", "gruppo": "Hosting e deploy", "ordine": 10}, {"id": 13, "url": "https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/backup-db.yml", "nome": "Workflow Backup DB", "app_id": "nestin", "gruppo": "Hosting e deploy", "ordine": 20}, {"id": 14, "url": "https://github.com/IpaMedia-NestIN/NestIN/actions/workflows/migrate-db.yml", "nome": "Workflow Migrazioni", "app_id": "nestin", "gruppo": "Hosting e deploy", "ordine": 30}]');
insert into ipamonitor.utenti (email) values ('loriscuba@gmail.com') on conflict do nothing;
select setval(pg_get_serial_sequence('ipamonitor.siti','id'), (select max(id) from ipamonitor.siti));
select setval(pg_get_serial_sequence('ipamonitor.link','id'), (select max(id) from ipamonitor.link));
