-- شغّل هذا الملف كاملاً مرة واحدة في Supabase: SQL Editor -> New query -> Run

create table if not exists public.records (
  kind text not null,
  id text not null,
  data jsonb not null default '{}'::jsonb,
  updated_at bigint not null,
  deleted boolean not null default false,
  server_ts timestamptz not null default now(),
  primary key (kind, id)
);

create or replace function public.set_server_ts() returns trigger as $$
begin
  new.server_ts = now();
  return new;
end;
$$ language plpgsql;

drop trigger if exists records_ts on public.records;
create trigger records_ts before insert or update on public.records
  for each row execute function public.set_server_ts();

create index if not exists records_server_ts_idx on public.records (server_ts);

-- صلاحيات الوصول عبر الـ API (ضرورية إذا لم يُفعَّل خيار Grant API access عند إنشاء المشروع)
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.records to authenticated;

alter table public.records enable row level security;
drop policy if exists "office all" on public.records;
create policy "office all" on public.records
  for all to authenticated using (true) with check (true);

-- المزامنة الفورية
alter publication supabase_realtime add table public.records;

-- مخزن الصور والخرائط (خاص)
insert into storage.buckets (id, name, public)
values ('files', 'files', false)
on conflict (id) do nothing;

drop policy if exists "office files" on storage.objects;
create policy "office files" on storage.objects
  for all to authenticated
  using (bucket_id = 'files') with check (bucket_id = 'files');
