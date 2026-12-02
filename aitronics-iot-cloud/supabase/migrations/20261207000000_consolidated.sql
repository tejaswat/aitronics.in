-- AItronics installer. Unknown or modified schemas are rejected; no data is reset.
begin;
select pg_advisory_xact_lock(hashtext('aitronics_org_schema_installer'));
create temporary table aitronics_fingerprint_setup (unused boolean) on commit drop;
create function pg_temp.aitronics_schema_fingerprint() returns text
language sql stable set search_path = pg_catalog as $fingerprint$
  with objects as (
    select 'table' as kind, c.relname::text as name,
      concat_ws('|', c.relkind, c.relrowsecurity, c.relforcerowsecurity) as definition
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_' and c.relkind in ('r', 'p')
    union all
    select 'column', c.relname || '.' || a.attname,
      concat_ws('|', a.attnum, format_type(a.atttypid, a.atttypmod), a.attnotnull, a.attidentity,
        coalesce(pg_get_expr(d.adbin, d.adrelid), ''))
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
    left join pg_attrdef d on d.adrelid = c.oid and d.adnum = a.attnum
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_' and c.relkind in ('r', 'p')
    union all
    select 'constraint', c.relname || '.' || x.conname, pg_get_constraintdef(x.oid)
    from pg_constraint x join pg_class c on c.oid = x.conrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_'
    union all
    select 'index', c.relname || '.' || i.relname, pg_get_indexdef(i.oid)
    from pg_index x join pg_class c on c.oid = x.indrelid join pg_class i on i.oid = x.indexrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_'
    union all
    select 'trigger', c.relname || '.' || t.tgname, pg_get_triggerdef(t.oid) || '|' || t.tgenabled::text
    from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_' and not t.tgisinternal
    union all
    select 'policy', c.relname || '.' || p.polname,
      concat_ws('|', p.polcmd, p.polpermissive,
        array_to_string(array(select case when r = 0 then 'PUBLIC' else pg_get_userbyid(r) end from unnest(p.polroles) r order by 1), ','),
        coalesce(pg_get_expr(p.polqual, p.polrelid), ''), coalesce(pg_get_expr(p.polwithcheck, p.polrelid), ''))
    from pg_policy p join pg_class c on c.oid = p.polrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_'
    union all
    select 'function', p.oid::regprocedure::text, pg_get_functiondef(p.oid)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and left(p.proname, 14) = 'aitronics_org_' and p.prokind = 'f'
    union all
    select 'table grant', c.relname || '.' || coalesce(r.rolname, 'PUBLIC') || '.' || x.privilege_type,
      x.is_grantable::text
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) x
    left join pg_roles r on r.oid = x.grantee
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_' and c.relkind in ('r', 'p')
      and (x.grantee = 0 or r.rolname in ('anon', 'authenticated'))
    union all
    select 'column grant', c.relname || '.' || a.attname || '.' || coalesce(r.rolname, 'PUBLIC') || '.' || x.privilege_type,
      x.is_grantable::text
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
    cross join lateral aclexplode(a.attacl) x
    left join pg_roles r on r.oid = x.grantee
    where n.nspname = 'public' and left(c.relname, 14) = 'aitronics_org_' and c.relkind in ('r', 'p')
      and (x.grantee = 0 or r.rolname in ('anon', 'authenticated'))
    union all
    select 'function grant', p.oid::regprocedure::text || '.' || coalesce(r.rolname, 'PUBLIC') || '.' || x.privilege_type,
      x.is_grantable::text
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
    left join pg_roles r on r.oid = x.grantee
    where n.nspname = 'public' and left(p.proname, 14) = 'aitronics_org_' and p.prokind = 'f'
      and (x.grantee = 0 or r.rolname in ('anon', 'authenticated'))
  )
  select md5(coalesce(string_agg(jsonb_build_array(kind, name, definition)::text, E'\n' order by kind, name, definition), ''))
  from objects
$fingerprint$;

do $aitronics_install$
declare state text := pg_temp.aitronics_schema_fingerprint();
begin
  if current_setting('server_version_num')::integer / 10000 <> 15 then
    raise exception 'AItronics installer supports PostgreSQL 15 only; validate schema fingerprints for other versions';
  end if;
  if state not in ('d41d8cd98f00b204e9800998ecf8427e', 'c37020658d9a46096b66e2f5b2a620b1', 'fef7817ee449297d6ca48a2d5ebf3e37', '035da02948874017d8a5e802b48cfb0c', 'd4e382b9b533dc0b86b0a3ab59fc660b', '684ff6878a0c59d807c295e4d3a0dca5', 'aeb7377c4853ff0ee7dc092c1a8c22c5') then
    raise exception 'Unrecognized AItronics schema or privileges; installation stopped without changes';
  end if;
  if state = 'd41d8cd98f00b204e9800998ecf8427e' then
    execute $aitronics_initial$
create table public.aitronics_org_approved_users (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table public.aitronics_org_organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  broker_provider text not null default 'emqx'
    check (broker_provider in ('emqx', 'mosquitto'))
);

create table public.aitronics_org_members (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.aitronics_org_organizations(id),
  user_id uuid not null references auth.users(id),
  role text not null check (role in ('admin', 'manager', 'operator', 'viewer')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (organization_id, user_id)
);

create table public.aitronics_org_devices (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.aitronics_org_organizations(id),
  name text not null check (length(btrim(name)) between 1 and 100),
  serial_number text not null check (length(btrim(serial_number)) between 1 and 100),
  status text not null default 'registered' check (status in ('registered', 'disabled', 'maintenance')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create unique index aitronics_org_devices_active_serial on public.aitronics_org_devices (organization_id, serial_number) where deleted_at is null;
create index aitronics_org_devices_created on public.aitronics_org_devices (organization_id, created_at desc) where deleted_at is null;
create index aitronics_org_members_user_org on public.aitronics_org_members (user_id, organization_id) where deleted_at is null;

create function public.aitronics_org_is_approved()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.aitronics_org_approved_users a
    where a.user_id = auth.uid() and a.deleted_at is null
  );
$$;
revoke all on function public.aitronics_org_is_approved() from public;
grant execute on function public.aitronics_org_is_approved() to authenticated;

create function public.aitronics_org_is_member(target_org uuid, allowed_roles text[] default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.aitronics_org_members m
    join public.aitronics_org_organizations o on o.id = m.organization_id
    where m.organization_id = target_org and m.user_id = auth.uid()
      and m.deleted_at is null and o.deleted_at is null
      and public.aitronics_org_is_approved()
      and (allowed_roles is null or m.role = any(allowed_roles))
  );
$$;
revoke all on function public.aitronics_org_is_member(uuid, text[]) from public;
grant execute on function public.aitronics_org_is_member(uuid, text[]) to authenticated;

create function public.aitronics_org_create_organization(organization_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.aitronics_org_is_approved() then raise exception 'Access not approved'; end if;
  if organization_name is null or length(btrim(organization_name)) not between 1 and 100 then
    raise exception 'Invalid organization name';
  end if;
  insert into public.aitronics_org_organizations (name) values (btrim(organization_name)) returning id into new_id;
  insert into public.aitronics_org_members (organization_id, user_id, role) values (new_id, auth.uid(), 'admin');
  return new_id;
end;
$$;
revoke all on function public.aitronics_org_create_organization(text) from public;
grant execute on function public.aitronics_org_create_organization(text) to authenticated;

create function public.aitronics_org_touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
create trigger aitronics_org_approved_updated before update on public.aitronics_org_approved_users for each row execute function public.aitronics_org_touch_updated_at();
create trigger aitronics_org_organizations_updated before update on public.aitronics_org_organizations for each row execute function public.aitronics_org_touch_updated_at();
create trigger aitronics_org_members_updated before update on public.aitronics_org_members for each row execute function public.aitronics_org_touch_updated_at();
create trigger aitronics_org_devices_updated before update on public.aitronics_org_devices for each row execute function public.aitronics_org_touch_updated_at();

alter table public.aitronics_org_approved_users enable row level security;
alter table public.aitronics_org_organizations enable row level security;
alter table public.aitronics_org_members enable row level security;
alter table public.aitronics_org_devices enable row level security;

create policy aitronics_org_organizations_read on public.aitronics_org_organizations for select to authenticated
  using (public.aitronics_org_is_member(id));
create policy aitronics_org_members_read on public.aitronics_org_members for select to authenticated
  using (public.aitronics_org_is_member(organization_id));
create policy aitronics_org_devices_read on public.aitronics_org_devices for select to authenticated
  using (deleted_at is null and public.aitronics_org_is_member(organization_id));
create policy aitronics_org_devices_insert on public.aitronics_org_devices for insert to authenticated
  with check (deleted_at is null and public.aitronics_org_is_member(organization_id, array['admin', 'manager']));

revoke all on public.aitronics_org_approved_users, public.aitronics_org_organizations, public.aitronics_org_members, public.aitronics_org_devices from public, anon, authenticated;
grant select on public.aitronics_org_organizations, public.aitronics_org_members, public.aitronics_org_devices to authenticated;
grant insert (organization_id, name, serial_number) on public.aitronics_org_devices to authenticated;


create table public.aitronics_org_mqtt_credentials (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.aitronics_org_devices(id),
  username text not null unique,
  client_id text not null,
  password_hash text not null check (password_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create unique index aitronics_org_mqtt_active_device
  on public.aitronics_org_mqtt_credentials (device_id) where deleted_at is null;
create trigger aitronics_org_mqtt_credentials_updated before update
  on public.aitronics_org_mqtt_credentials for each row
  execute function public.aitronics_org_touch_updated_at();
alter table public.aitronics_org_mqtt_credentials enable row level security;
revoke all on public.aitronics_org_mqtt_credentials from public, anon, authenticated;

create function public.aitronics_org_set_broker(target_org uuid, provider text)
returns void language plpgsql security definer set search_path = '' as $$
declare existing_provider text;
begin
  if provider is null or provider not in ('emqx', 'mosquitto') then
    raise exception 'Invalid broker';
  end if;
  if not public.aitronics_org_is_member(target_org, array['admin']) then
    raise exception 'Organization not found or permission denied';
  end if;
  select broker_provider into existing_provider
    from public.aitronics_org_organizations where id = target_org for update;
  if existing_provider <> provider and exists (
    select 1 from public.aitronics_org_mqtt_credentials c
    join public.aitronics_org_devices d on d.id = c.device_id
    where d.organization_id = target_org and c.deleted_at is null
  ) then
    raise exception 'Active credentials prevent broker switching';
  end if;
  update public.aitronics_org_organizations set broker_provider = provider where id = target_org;
end;
$$;
revoke all on function public.aitronics_org_set_broker(uuid, text) from public;
grant execute on function public.aitronics_org_set_broker(uuid, text) to authenticated;

create function public.aitronics_org_issue_mqtt_credential(
  target_device uuid, credential_hash text, expected_broker text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  target_org uuid;
  actual_broker text;
  credential_username text := 'ait-' || gen_random_uuid()::text;
  credential_client_id text := 'ait-' || target_device::text;
begin
  select d.organization_id into target_org from public.aitronics_org_devices d
    where d.id = target_device and d.deleted_at is null and d.status = 'registered';
  if target_org is null or not public.aitronics_org_is_member(target_org, array['admin', 'manager']) then
    raise exception 'Device not found or permission denied';
  end if;
  select broker_provider into actual_broker
    from public.aitronics_org_organizations where id = target_org and deleted_at is null for update;
  if actual_broker is null or actual_broker is distinct from expected_broker then
    raise exception 'Broker selection changed';
  end if;
  if credential_hash is null or credential_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid credential hash';
  end if;
  insert into public.aitronics_org_mqtt_credentials
    (device_id, username, client_id, password_hash)
    values (target_device, credential_username, credential_client_id, credential_hash);
  return jsonb_build_object(
    'username', credential_username,
    'clientId', credential_client_id,
    'topicPrefix', 'tenant/' || target_org::text || '/device/' || target_device::text,
    'broker', actual_broker
  );
end;
$$;
revoke all on function public.aitronics_org_issue_mqtt_credential(uuid, text, text) from public;
grant execute on function public.aitronics_org_issue_mqtt_credential(uuid, text, text) to authenticated;

create function public.aitronics_org_mqtt_lookup(credential_username text, credential_client_id text)
returns table (password_hash text, organization_id uuid, device_id uuid)
language sql stable security definer set search_path = '' as $$
  select c.password_hash, d.organization_id, d.id
  from public.aitronics_org_mqtt_credentials c
  join public.aitronics_org_devices d on d.id = c.device_id
  join public.aitronics_org_organizations o on o.id = d.organization_id
  where c.username = credential_username and c.client_id = credential_client_id
    and c.deleted_at is null and d.deleted_at is null and d.status = 'registered'
    and o.deleted_at is null and o.broker_provider = 'emqx'
$$;
revoke all on function public.aitronics_org_mqtt_lookup(text, text) from public, anon, authenticated;


create table public.aitronics_org_audit_logs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  actor_user_id uuid,
  entity_type text not null,
  entity_id uuid not null,
  action text not null check (action in ('insert', 'update', 'delete')),
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index aitronics_org_audit_logs_org_created
  on public.aitronics_org_audit_logs (organization_id, created_at desc, id desc);
alter table public.aitronics_org_audit_logs enable row level security;
revoke all on public.aitronics_org_audit_logs from public, anon, authenticated;
grant select on public.aitronics_org_audit_logs to authenticated;
create policy aitronics_org_audit_logs_read on public.aitronics_org_audit_logs
  for select to authenticated
  using (public.aitronics_org_is_member(organization_id, array['admin']));

create function public.aitronics_org_audit_snapshot(entity text, source jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when source is null then null else jsonb_strip_nulls(
    case entity
      when 'organization' then jsonb_build_object(
        'name', source->'name', 'broker_provider', source->'broker_provider', 'deleted_at', source->'deleted_at')
      when 'member' then jsonb_build_object(
        'user_id', source->'user_id', 'role', source->'role', 'deleted_at', source->'deleted_at')
      when 'device' then jsonb_build_object(
        'name', source->'name', 'serial_number', source->'serial_number',
        'status', source->'status', 'deleted_at', source->'deleted_at')
      when 'mqtt_credential' then jsonb_build_object(
        'device_id', source->'device_id', 'username', source->'username',
        'client_id', source->'client_id', 'deleted_at', source->'deleted_at')
    end
  ) end
$$;
revoke all on function public.aitronics_org_audit_snapshot(text, jsonb) from public, anon, authenticated;

create function public.aitronics_org_record_audit()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  old_row jsonb;
  new_row jsonb;
  row_data jsonb;
  old_snapshot jsonb;
  new_snapshot jsonb;
  kind text;
  org_id uuid;
begin
  if tg_op <> 'INSERT' then old_row := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then new_row := to_jsonb(new); end if;
  row_data := coalesce(new_row, old_row);
  kind := case tg_table_name
    when 'aitronics_org_organizations' then 'organization'
    when 'aitronics_org_members' then 'member'
    when 'aitronics_org_devices' then 'device'
    when 'aitronics_org_mqtt_credentials' then 'mqtt_credential'
    else null
  end;
  if kind is null then raise exception 'Unsupported audit source'; end if;
  if kind = 'organization' then
    org_id := (row_data->>'id')::uuid;
  elsif kind = 'mqtt_credential' then
    select d.organization_id into org_id from public.aitronics_org_devices d
      where d.id = (row_data->>'device_id')::uuid;
  else
    org_id := (row_data->>'organization_id')::uuid;
  end if;
  if org_id is null then raise exception 'Audit organization missing'; end if;
  old_snapshot := public.aitronics_org_audit_snapshot(kind, old_row);
  new_snapshot := public.aitronics_org_audit_snapshot(kind, new_row);
  if tg_op = 'UPDATE' and old_snapshot is not distinct from new_snapshot then return new; end if;
  insert into public.aitronics_org_audit_logs
    (organization_id, actor_user_id, entity_type, entity_id, action, old_data, new_data)
    values (org_id, auth.uid(), kind, (row_data->>'id')::uuid, lower(tg_op), old_snapshot, new_snapshot);
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.aitronics_org_record_audit() from public, anon, authenticated;

create trigger aitronics_org_organizations_audit after insert or update or delete
  on public.aitronics_org_organizations for each row execute function public.aitronics_org_record_audit();
create trigger aitronics_org_members_audit after insert or update or delete
  on public.aitronics_org_members for each row execute function public.aitronics_org_record_audit();
create trigger aitronics_org_devices_audit after insert or update or delete
  on public.aitronics_org_devices for each row execute function public.aitronics_org_record_audit();
create trigger aitronics_org_mqtt_credentials_audit after insert or update or delete
  on public.aitronics_org_mqtt_credentials for each row execute function public.aitronics_org_record_audit();

create policy aitronics_org_devices_update_name on public.aitronics_org_devices
  for update to authenticated
  using (deleted_at is null and public.aitronics_org_is_member(organization_id, array['admin', 'manager']))
  with check (deleted_at is null and public.aitronics_org_is_member(organization_id, array['admin', 'manager']));
grant update (name) on public.aitronics_org_devices to authenticated;
$aitronics_initial$;
    state := pg_temp.aitronics_schema_fingerprint();
    if state not in ('c37020658d9a46096b66e2f5b2a620b1', 'fef7817ee449297d6ca48a2d5ebf3e37') then
      raise exception 'AItronics initial schema verification failed; installation rolled back';
    end if;
  end if;
  if state in ('c37020658d9a46096b66e2f5b2a620b1', 'fef7817ee449297d6ca48a2d5ebf3e37') then
    execute $aitronics_admin$
create table public.aitronics_org_platform_admins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create trigger aitronics_org_platform_admins_updated before update
  on public.aitronics_org_platform_admins for each row execute function public.aitronics_org_touch_updated_at();

create table public.aitronics_org_platform_settings (
  singleton boolean primary key default true check (singleton),
  emqx_enabled boolean not null default true,
  mosquitto_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.aitronics_org_platform_settings (singleton) values (true);
create trigger aitronics_org_platform_settings_updated before update
  on public.aitronics_org_platform_settings for each row execute function public.aitronics_org_touch_updated_at();

create table public.aitronics_org_platform_audit (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid not null,
  action text not null,
  target_user_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.aitronics_org_platform_admins enable row level security;
alter table public.aitronics_org_platform_settings enable row level security;
alter table public.aitronics_org_platform_audit enable row level security;
revoke all on public.aitronics_org_platform_admins, public.aitronics_org_platform_settings,
  public.aitronics_org_platform_audit from public, anon, authenticated;

create function public.aitronics_org_is_platform_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.aitronics_org_is_approved() and exists (
    select 1 from public.aitronics_org_platform_admins a
    where a.user_id = auth.uid() and a.deleted_at is null
  )
$$;
revoke all on function public.aitronics_org_is_platform_admin() from public, anon, authenticated;
grant execute on function public.aitronics_org_is_platform_admin() to authenticated;

grant select on public.aitronics_org_approved_users, public.aitronics_org_platform_admins,
  public.aitronics_org_platform_settings, public.aitronics_org_platform_audit to authenticated;
create policy aitronics_org_approved_admin_read on public.aitronics_org_approved_users
  for select to authenticated using (public.aitronics_org_is_platform_admin());
create policy aitronics_org_platform_admins_read on public.aitronics_org_platform_admins
  for select to authenticated using (public.aitronics_org_is_platform_admin());
create policy aitronics_org_platform_settings_read on public.aitronics_org_platform_settings
  for select to authenticated using (public.aitronics_org_is_platform_admin());
create policy aitronics_org_platform_audit_read on public.aitronics_org_platform_audit
  for select to authenticated using (public.aitronics_org_is_platform_admin());

create function public.aitronics_org_set_user_approval(target_user uuid, approved boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare changed integer;
begin
  perform 1 from public.aitronics_org_platform_settings where singleton for update;
  if not public.aitronics_org_is_platform_admin() then raise exception 'Platform administrator required'; end if;
  if target_user is null or approved is null then raise exception 'Invalid user or approval'; end if;
  if not approved and exists (
    select 1 from public.aitronics_org_platform_admins where user_id = target_user and deleted_at is null
  ) then raise exception 'Remove platform administrator role before revoking access'; end if;
  if approved then
    insert into public.aitronics_org_approved_users (user_id) values (target_user)
      on conflict (user_id) do update set deleted_at = null
      where public.aitronics_org_approved_users.deleted_at is not null;
  else
    update public.aitronics_org_approved_users set deleted_at = now()
      where user_id = target_user and deleted_at is null;
  end if;
  get diagnostics changed = row_count;
  if changed = 0 then raise exception 'User approval is already in the requested state or user not found'; end if;
  insert into public.aitronics_org_platform_audit (actor_user_id, action, target_user_id)
    values (auth.uid(), case when approved then 'user.approved' else 'user.revoked' end, target_user);
end;
$$;
revoke all on function public.aitronics_org_set_user_approval(uuid, boolean) from public, anon, authenticated;
grant execute on function public.aitronics_org_set_user_approval(uuid, boolean) to authenticated;

create function public.aitronics_org_set_platform_admin(target_user uuid, enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare changed integer;
begin
  perform 1 from public.aitronics_org_platform_settings where singleton for update;
  if not public.aitronics_org_is_platform_admin() then raise exception 'Platform administrator required'; end if;
  if target_user is null or enabled is null then raise exception 'Invalid user or role'; end if;
  if not enabled and target_user = auth.uid() then raise exception 'Cannot remove your own platform administrator role'; end if;
  if enabled then
    if not exists (select 1 from public.aitronics_org_approved_users where user_id = target_user and deleted_at is null)
      then raise exception 'User must be approved first'; end if;
    insert into public.aitronics_org_platform_admins (user_id) values (target_user)
      on conflict (user_id) do update set deleted_at = null
      where public.aitronics_org_platform_admins.deleted_at is not null;
  else
    update public.aitronics_org_platform_admins set deleted_at = now()
      where user_id = target_user and deleted_at is null;
  end if;
  get diagnostics changed = row_count;
  if changed = 0 then raise exception 'Role is already in the requested state or user not found'; end if;
  insert into public.aitronics_org_platform_audit (actor_user_id, action, target_user_id)
    values (auth.uid(), case when enabled then 'admin.granted' else 'admin.removed' end, target_user);
end;
$$;
revoke all on function public.aitronics_org_set_platform_admin(uuid, boolean) from public, anon, authenticated;
grant execute on function public.aitronics_org_set_platform_admin(uuid, boolean) to authenticated;

create function public.aitronics_org_set_provider_availability(provider text, enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.aitronics_org_platform_settings where singleton for update;
  if not public.aitronics_org_is_platform_admin() then raise exception 'Platform administrator required'; end if;
  if provider is null or provider not in ('emqx', 'mosquitto') or enabled is null then raise exception 'Invalid broker'; end if;
  update public.aitronics_org_platform_settings set
    emqx_enabled = case when provider = 'emqx' then enabled else emqx_enabled end,
    mosquitto_enabled = case when provider = 'mosquitto' then enabled else mosquitto_enabled end
    where singleton;
  insert into public.aitronics_org_platform_audit (actor_user_id, action, details)
    values (auth.uid(), 'broker.availability', jsonb_build_object('provider', provider, 'enabled', enabled));
end;
$$;
revoke all on function public.aitronics_org_set_provider_availability(text, boolean) from public, anon, authenticated;
grant execute on function public.aitronics_org_set_provider_availability(text, boolean) to authenticated;

create or replace function public.aitronics_org_create_organization(organization_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_id uuid; settings public.aitronics_org_platform_settings%rowtype; provider text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if organization_name is null or length(btrim(organization_name)) not between 1 and 100 then
    raise exception 'Invalid organization name';
  end if;
  select * into strict settings from public.aitronics_org_platform_settings where singleton for share;
  if not public.aitronics_org_is_approved() then raise exception 'Access not approved'; end if;
  provider := case when settings.emqx_enabled then 'emqx' when settings.mosquitto_enabled then 'mosquitto' else null end;
  if provider is null then raise exception 'No broker provider is enabled'; end if;
  insert into public.aitronics_org_organizations (name, broker_provider) values (btrim(organization_name), provider) returning id into new_id;
  insert into public.aitronics_org_members (organization_id, user_id, role) values (new_id, auth.uid(), 'admin');
  return new_id;
end;
$$;

create or replace function public.aitronics_org_set_broker(target_org uuid, provider text)
returns void language plpgsql security definer set search_path = '' as $$
declare existing_provider text; settings public.aitronics_org_platform_settings%rowtype;
begin
  if provider is null or provider not in ('emqx', 'mosquitto') then raise exception 'Invalid broker'; end if;
  if not public.aitronics_org_is_member(target_org, array['admin']) then raise exception 'Organization not found or permission denied'; end if;
  select * into strict settings from public.aitronics_org_platform_settings where singleton for share;
  if not public.aitronics_org_is_member(target_org, array['admin']) then raise exception 'Organization not found or permission denied'; end if;
  if (provider = 'emqx' and not settings.emqx_enabled) or (provider = 'mosquitto' and not settings.mosquitto_enabled)
    then raise exception 'Broker provider disabled by platform'; end if;
  select broker_provider into existing_provider
    from public.aitronics_org_organizations where id = target_org for update;
  if existing_provider <> provider and exists (
    select 1 from public.aitronics_org_mqtt_credentials c
    join public.aitronics_org_devices d on d.id = c.device_id
    where d.organization_id = target_org and c.deleted_at is null
  ) then raise exception 'Active credentials prevent broker switching'; end if;
  update public.aitronics_org_organizations set broker_provider = provider where id = target_org;
end;
$$;

create or replace function public.aitronics_org_issue_mqtt_credential(
  target_device uuid, credential_hash text, expected_broker text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  target_org uuid;
  actual_broker text;
  settings public.aitronics_org_platform_settings%rowtype;
  credential_username text := 'ait-' || gen_random_uuid()::text;
  credential_client_id text := 'ait-' || target_device::text;
begin
  select d.organization_id into target_org from public.aitronics_org_devices d
    where d.id = target_device and d.deleted_at is null and d.status = 'registered';
  if target_org is null or not public.aitronics_org_is_member(target_org, array['admin', 'manager']) then
    raise exception 'Device not found or permission denied';
  end if;
  select * into strict settings from public.aitronics_org_platform_settings where singleton for share;
  if not public.aitronics_org_is_member(target_org, array['admin', 'manager']) then
    raise exception 'Device not found or permission denied';
  end if;
  select broker_provider into actual_broker
    from public.aitronics_org_organizations where id = target_org and deleted_at is null for update;
  if actual_broker is null or actual_broker is distinct from expected_broker then raise exception 'Broker selection changed'; end if;
  if (actual_broker = 'emqx' and not settings.emqx_enabled) or (actual_broker = 'mosquitto' and not settings.mosquitto_enabled)
    then raise exception 'Broker provider disabled by platform'; end if;
  if credential_hash is null or credential_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid credential hash'; end if;
  insert into public.aitronics_org_mqtt_credentials (device_id, username, client_id, password_hash)
    values (target_device, credential_username, credential_client_id, credential_hash);
  return jsonb_build_object('username', credential_username, 'clientId', credential_client_id,
    'topicPrefix', 'tenant/' || target_org::text || '/device/' || target_device::text, 'broker', actual_broker);
end;
$$;
$aitronics_admin$;
    state := pg_temp.aitronics_schema_fingerprint();
    if state not in ('035da02948874017d8a5e802b48cfb0c', 'd4e382b9b533dc0b86b0a3ab59fc660b') then
      raise exception 'AItronics admin schema verification failed; installation rolled back';
    end if;
  end if;
  if state in ('035da02948874017d8a5e802b48cfb0c', 'd4e382b9b533dc0b86b0a3ab59fc660b') then
    execute $aitronics_lifecycle$
alter table public.aitronics_org_organizations
  add column platform_suspended_at timestamptz;

create or replace function public.aitronics_org_is_member(target_org uuid, allowed_roles text[] default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.aitronics_org_members m
    join public.aitronics_org_organizations o on o.id = m.organization_id
    where m.organization_id = target_org and m.user_id = auth.uid()
      and m.deleted_at is null and o.deleted_at is null and o.platform_suspended_at is null
      and public.aitronics_org_is_approved()
      and (allowed_roles is null or m.role = any(allowed_roles))
  );
$$;

create function public.aitronics_org_list_platform_organizations(after_id uuid default null)
returns table (id uuid, name text, broker_provider text, created_at timestamptz, platform_suspended_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.aitronics_org_is_platform_admin() then raise exception 'Platform administrator required'; end if;
  return query select o.id, o.name, o.broker_provider, o.created_at, o.platform_suspended_at
    from public.aitronics_org_organizations o
    where o.deleted_at is null and (after_id is null or o.id > after_id)
    order by o.id limit 100;
end;
$$;
revoke all on function public.aitronics_org_list_platform_organizations(uuid) from public, anon, authenticated;
grant execute on function public.aitronics_org_list_platform_organizations(uuid) to authenticated;

create function public.aitronics_org_set_organization_suspended(target_org uuid, suspended boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare changed integer;
begin
  perform 1 from public.aitronics_org_platform_settings where singleton for update;
  if not public.aitronics_org_is_platform_admin() then raise exception 'Platform administrator required'; end if;
  if target_org is null or suspended is null then raise exception 'Invalid organization or status'; end if;
  update public.aitronics_org_organizations
    set platform_suspended_at = case when suspended then now() else null end
    where id = target_org and deleted_at is null
      and (platform_suspended_at is not null) is distinct from suspended;
  get diagnostics changed = row_count;
  if changed = 0 then raise exception 'Organization not found or already in requested state'; end if;
  insert into public.aitronics_org_platform_audit (actor_user_id, action, details)
    values (auth.uid(), case when suspended then 'organization.suspended' else 'organization.reactivated' end,
      jsonb_build_object('organization_id', target_org));
end;
$$;
revoke all on function public.aitronics_org_set_organization_suspended(uuid, boolean) from public, anon, authenticated;
grant execute on function public.aitronics_org_set_organization_suspended(uuid, boolean) to authenticated;
$aitronics_lifecycle$;
    state := pg_temp.aitronics_schema_fingerprint();
    if state not in ('684ff6878a0c59d807c295e4d3a0dca5', 'aeb7377c4853ff0ee7dc092c1a8c22c5') then
      raise exception 'AItronics lifecycle schema verification failed; installation rolled back';
    end if;
  end if;
  raise notice 'AItronics schema is up to date';
end;
$aitronics_install$;
drop function pg_temp.aitronics_schema_fingerprint();
commit;
