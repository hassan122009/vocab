-- مفرداتي: كل قاعدة البيانات في ملف واحد. الصقه في Supabase ← SQL Editor ← Run على مشروع جديد فاضي (مرة واحدة).

-- ======== 001_phase1.sql ========
-- ============================================================
-- Vocabulary app - Phase 1 schema (tables + RLS + storage + helpers)
-- Safe to run once on a fresh project / alongside other apps:
-- every object is prefixed or uniquely named.
-- ============================================================

-- ---------- tables ----------
create table public.courses (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title       text not null,
  cover_path  text,
  description text,
  position    int  not null default 0,
  created_at  timestamptz not null default now()
);

create table public.sections (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  course_id  uuid not null references public.courses(id) on delete cascade,
  parent_id  uuid references public.sections(id) on delete cascade,
  title      text not null,
  kind       text not null default 'lesson',          -- 'unit' | 'lesson' (free tree, any depth)
  position   int  not null default 0,
  done       boolean not null default false,          -- kept in sync by trigger below
  created_at timestamptz not null default now()
);

create table public.uploads (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  section_id    uuid references public.sections(id) on delete set null,
  tg_file_id    text,
  tg_chat_id    bigint,
  tg_message_id bigint,
  mime          text,
  status        text not null default 'received'
                check (status in ('received','processing','review','approved','failed')),
  ai_raw        jsonb,
  error         text,
  created_at    timestamptz not null default now()
);

create table public.words (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  section_id    uuid not null references public.sections(id) on delete cascade,
  en            text not null,
  pos           text,
  ar            text,
  ar_source     text not null default 'book' check (ar_source in ('book','ai')),
  pron_ar       text,
  example_en    text,
  image_path    text,
  image_credit  text,
  audio_path    text,
  done          boolean not null default false,
  status        text not null default 'approved' check (status in ('draft','approved')),
  upload_id     uuid references public.uploads(id) on delete set null,
  position      int  not null default 0,
  created_at    timestamptz not null default now()
);

create table public.quiz_attempts (
  id             uuid primary key default gen_random_uuid(),
  owner_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  section_id     uuid not null references public.sections(id) on delete cascade,
  mode           text not null,
  score          int  not null,
  total          int  not null,
  wrong_word_ids uuid[] not null default '{}',
  created_at     timestamptz not null default now()
);

create table public.profiles (
  owner_id          uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  telegram_user_id  bigint unique,
  target_section_id uuid references public.sections(id) on delete set null,
  link_code         text unique
);

-- ---------- indexes (foreign keys + hot paths) ----------
create index on public.courses (owner_id, position);
create index on public.sections (course_id, parent_id, position);
create index on public.sections (owner_id);
create index on public.words (section_id, status, position);
create index on public.words (owner_id);
create index on public.words (upload_id);
create index on public.uploads (owner_id, status);
create index on public.uploads (section_id);
create index on public.quiz_attempts (section_id, created_at desc);
create index on public.quiz_attempts (owner_id);
create index on public.profiles (target_section_id);

-- ---------- row level security ----------
alter table public.courses       enable row level security;
alter table public.sections      enable row level security;
alter table public.uploads       enable row level security;
alter table public.words         enable row level security;
alter table public.quiz_attempts enable row level security;
alter table public.profiles      enable row level security;

-- plain owner policies
create policy "owner_all" on public.courses for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owner_all" on public.uploads for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owner_all" on public.quiz_attempts for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owner_all" on public.profiles for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

-- parent must also belong to the same owner (nobody can attach rows to someone else's tree)
create policy "owner_all" on public.sections for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (
    owner_id = (select auth.uid())
    and exists (select 1 from public.courses c where c.id = course_id and c.owner_id = (select auth.uid()))
  );
create policy "owner_all" on public.words for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (
    owner_id = (select auth.uid())
    and exists (select 1 from public.sections s where s.id = section_id and s.owner_id = (select auth.uid()))
  );

-- explicit grants: nothing for anon, full CRUD (filtered by RLS) for the signed-in user
revoke all on public.courses, public.sections, public.uploads, public.words,
              public.quiz_attempts, public.profiles from anon;
grant select, insert, update, delete on public.courses, public.sections, public.uploads,
      public.words, public.quiz_attempts to authenticated;

-- profiles: the app may NOT set telegram_user_id (only the bot's service role links it)
revoke all on public.profiles from authenticated;
grant select on public.profiles to authenticated;
grant insert (owner_id, link_code, target_section_id) on public.profiles to authenticated;
grant update (link_code, target_section_id)           on public.profiles to authenticated;

-- ---------- read-only helper views (respect RLS of the caller) ----------
-- progress per lesson: approved words only
create view public.section_word_counts with (security_invoker = true) as
select w.owner_id, w.section_id, s.course_id,
       count(*)::int                         as total,
       (count(*) filter (where w.done))::int as done_count
from public.words w
join public.sections s on s.id = w.section_id
where w.status = 'approved'
group by w.owner_id, w.section_id, s.course_id;

-- distractor pool for tests (same course)
create view public.course_words with (security_invoker = true) as
select w.id, w.owner_id, w.section_id, s.course_id, w.en, w.ar
from public.words w
join public.sections s on s.id = w.section_id
where w.status = 'approved';

revoke all on public.section_word_counts, public.course_words from anon;
grant select on public.section_word_counts, public.course_words to authenticated;

-- ---------- keep sections.done in sync with its words ----------
create or replace function public.sync_section_done()
returns trigger language plpgsql set search_path = '' as $$
declare sid uuid; v boolean;
begin
  for sid in
    select distinct x
    from unnest(array[
      case when tg_op <> 'INSERT' then old.section_id end,
      case when tg_op <> 'DELETE' then new.section_id end
    ]) as x
    where x is not null
  loop
    select coalesce(bool_and(w.done), false) into v
    from public.words w where w.section_id = sid and w.status = 'approved';
    update public.sections s set done = v where s.id = sid and s.done is distinct from v;
  end loop;
  return null;
end $$;

create trigger words_sync_section_done
after insert or update of done, status, section_id or delete on public.words
for each row execute function public.sync_section_done();

-- ---------- storage: small PUBLIC assets only (covers + word pictures) ----------
-- originals of book photos stay in Telegram; nothing private goes in these buckets.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('covers',      'covers',      true, 1048576, array['image/jpeg','image/png','image/webp']),
  ('word-images', 'word-images', true,  524288, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- files live under  <user id>/<file>  ; a user can only touch his own folder
create policy "vocab_assets_select_own" on storage.objects for select to authenticated
  using (bucket_id in ('covers','word-images') and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "vocab_assets_insert_own" on storage.objects for insert to authenticated
  with check (bucket_id in ('covers','word-images') and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "vocab_assets_update_own" on storage.objects for update to authenticated
  using (bucket_id in ('covers','word-images') and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id in ('covers','word-images') and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "vocab_assets_delete_own" on storage.objects for delete to authenticated
  using (bucket_id in ('covers','word-images') and (storage.foldername(name))[1] = (select auth.uid())::text);

-- ======== 002_phase2_3.sql ========
-- Phase 2/3 additions (already applied to the project as "vocab_phase2_3_additions")
alter table public.profiles add column link_code_expires_at timestamptz;
grant insert (owner_id, link_code, link_code_expires_at, target_section_id) on public.profiles to authenticated;
grant update (link_code, link_code_expires_at, target_section_id) on public.profiles to authenticated;

alter table public.uploads
  add column media_group_id text,
  add column file_name text,
  add column caption text,
  add column words_count int not null default 0;
create index on public.uploads (media_group_id) where media_group_id is not null;
create index on public.uploads (owner_id, created_at desc);

alter table public.words
  add column image_query text,
  add column confidence real,
  add column audio_credit text;

create unique index courses_owner_title_uq on public.courses (owner_id, lower(title));
create unique index sections_owner_parent_title_uq on public.sections
  (owner_id, course_id, coalesce(parent_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(title));

create table public.tg_claims (
  key        text primary key,
  created_at timestamptz not null default now()
);
alter table public.tg_claims enable row level security;
revoke all on public.tg_claims from anon, authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('word-audio', 'word-audio', true, 262144, array['audio/ogg','audio/mpeg','audio/mp4','audio/webm'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- ======== 003_app_config.sql ========
create table public.app_config (
  key   text primary key,
  value text not null
);
alter table public.app_config enable row level security;
revoke all on public.app_config from anon, authenticated;
comment on table public.app_config is 'Service-role only settings (e.g. app_url used for Telegram buttons).';
comment on table public.tg_claims is 'Service-role only: Telegram update_id dedupe and one-reply-per-album claims.';

-- harden a Supabase helper if this project has it (it must not be callable through the API)
do $$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'rls_auto_enable') then
    execute 'revoke execute on function public.rls_auto_enable() from anon, authenticated, public';
  end if;
end $$;
