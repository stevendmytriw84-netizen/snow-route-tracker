create table if not exists public.team_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Team member',
  role text not null default 'worker' check (role in ('admin', 'worker')),
  created_at timestamptz not null default now()
);

create table if not exists public.houses (
  id text primary key,
  name text not null,
  address text not null default '',
  pay numeric(10,2) not null default 0 check (pay >= 0),
  billing_type text not null default 'perVisit' check (billing_type in ('perVisit', 'monthly')),
  note text not null default '',
  lat double precision not null,
  lng double precision not null,
  status text not null default 'todo' check (status in ('todo', 'working', 'done')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

create table if not exists public.workdays (
  user_id uuid primary key references auth.users(id) on delete cascade,
  started_at timestamptz,
  ended_at timestamptz,
  rest_started_at timestamptz,
  rest_ms bigint not null default 0 check (rest_ms >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.worker_locations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  latitude double precision,
  longitude double precision,
  accuracy_m double precision,
  current_house_id text references public.houses(id) on delete set null,
  work_status text not null default 'off' check (work_status in ('off', 'working', 'resting')),
  sharing boolean not null default false,
  updated_at timestamptz not null default now(),
  check ((latitude is null) = (longitude is null))
);

create or replace function public.is_team_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.team_members
    where user_id = (select auth.uid()) and role = 'admin'
  );
$$;

create or replace function public.is_team_member()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.team_members where user_id = (select auth.uid())
  );
$$;

revoke all on function public.is_team_admin() from public;
revoke all on function public.is_team_member() from public;
grant execute on function public.is_team_admin() to authenticated;
grant execute on function public.is_team_member() to authenticated;

alter table public.team_members enable row level security;
alter table public.houses enable row level security;
alter table public.workdays enable row level security;
alter table public.worker_locations enable row level security;

drop policy if exists "Members can read team roster" on public.team_members;
create policy "Members can read team roster"
  on public.team_members for select to authenticated
  using (public.is_team_member());

drop policy if exists "Members can read route houses" on public.houses;
create policy "Members can read route houses"
  on public.houses for select to authenticated
  using (public.is_team_member());

drop policy if exists "Admins can add route houses" on public.houses;
create policy "Admins can add route houses"
  on public.houses for insert to authenticated
  with check (public.is_team_admin());

drop policy if exists "Members can update route status" on public.houses;
create policy "Members can update route status"
  on public.houses for update to authenticated
  using (public.is_team_member())
  with check (public.is_team_member());

drop policy if exists "Admins can delete route houses" on public.houses;
create policy "Admins can delete route houses"
  on public.houses for delete to authenticated
  using (public.is_team_admin());

drop policy if exists "Members can read workdays" on public.workdays;
create policy "Members can read workdays"
  on public.workdays for select to authenticated
  using (user_id = (select auth.uid()) or public.is_team_admin());

drop policy if exists "Workers can insert own workday" on public.workdays;
create policy "Workers can insert own workday"
  on public.workdays for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "Workers can update own workday" on public.workdays;
create policy "Workers can update own workday"
  on public.workdays for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "Workers and admins can read locations" on public.worker_locations;
create policy "Workers and admins can read locations"
  on public.worker_locations for select to authenticated
  using (user_id = (select auth.uid()) or public.is_team_admin());

drop policy if exists "Workers can insert own location" on public.worker_locations;
create policy "Workers can insert own location"
  on public.worker_locations for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "Workers can update own location" on public.worker_locations;
create policy "Workers can update own location"
  on public.worker_locations for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create or replace function public.guard_worker_location_updates()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.user_id is distinct from (select auth.uid()) then
    raise exception 'Workers can only update their own location';
  end if;
  if new.sharing and not exists (
    select 1 from public.workdays
    where user_id = new.user_id
      and started_at is not null
      and ended_at is null
      and rest_started_at is null
  ) then
    raise exception 'Location sharing requires an active workday outside a rest break';
  end if;
  if not new.sharing then
    new.latitude := null;
    new.longitude := null;
    new.accuracy_m := null;
    new.current_house_id := null;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists guard_worker_location on public.worker_locations;
create trigger guard_worker_location
  before insert or update on public.worker_locations
  for each row execute function public.guard_worker_location_updates();

create or replace function public.protect_house_details_from_workers()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_team_admin() and (
    new.name is distinct from old.name
    or new.address is distinct from old.address
    or new.pay is distinct from old.pay
    or new.billing_type is distinct from old.billing_type
    or new.note is distinct from old.note
    or new.lat is distinct from old.lat
    or new.lng is distinct from old.lng
    or new.created_at is distinct from old.created_at
    or new.id is distinct from old.id
    or new.updated_by is distinct from (select auth.uid())
  ) then
    raise exception 'Only an admin can edit customer details';
  end if;
  return new;
end;
$$;

drop trigger if exists protect_house_details on public.houses;
create trigger protect_house_details
  before update on public.houses
  for each row execute function public.protect_house_details_from_workers();

create or replace function public.add_invited_team_member()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.invited_at is null then
    return new;
  end if;
  insert into public.team_members (user_id, display_name, role)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), split_part(new.email, '@', 1)),
    'worker'
  )
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists add_invited_team_member on auth.users;
create trigger add_invited_team_member
  after insert on auth.users
  for each row execute function public.add_invited_team_member();

grant select on public.team_members, public.houses, public.workdays, public.worker_locations to authenticated;
grant insert, update on public.workdays, public.worker_locations to authenticated;
grant insert, update on public.houses to authenticated;
grant delete on public.houses to authenticated;

do $$
begin
  alter publication supabase_realtime add table public.team_members;
exception when duplicate_object then null;
end;
$$;

do $$
begin
  alter publication supabase_realtime add table public.houses;
exception when duplicate_object then null;
end;
$$;

do $$
begin
  alter publication supabase_realtime add table public.workdays;
exception when duplicate_object then null;
end;
$$;

do $$
begin
  alter publication supabase_realtime add table public.worker_locations;
exception when duplicate_object then null;
end;
$$;
