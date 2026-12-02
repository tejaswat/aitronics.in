\set ON_ERROR_STOP on
begin;
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000021'),
  ('00000000-0000-0000-0000-000000000022'),
  ('00000000-0000-0000-0000-000000000023'),
  ('00000000-0000-0000-0000-000000000024');
insert into public.aitronics_org_approved_users (user_id) values
  ('00000000-0000-0000-0000-000000000021'),
  ('00000000-0000-0000-0000-000000000022'),
  ('00000000-0000-0000-0000-000000000023'),
  ('00000000-0000-0000-0000-000000000024');

set local role authenticated;
do $$
declare
  org_id uuid;
  dev_id uuid;
  event_count integer;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000021', true);
  org_id := public.aitronics_org_create_organization('Audit tenant');
  insert into public.aitronics_org_devices (organization_id, name, serial_number)
    values (org_id, 'Original', 'audit-device') returning id into dev_id;
  update public.aitronics_org_devices set name = 'Renamed' where id = dev_id;
  if not exists (
    select 1 from public.aitronics_org_audit_logs
    where organization_id = org_id and entity_type = 'device' and entity_id = dev_id
      and action = 'update' and actor_user_id = auth.uid()
      and old_data->>'name' = 'Original' and new_data->>'name' = 'Renamed'
  ) then raise exception 'Device rename was not audited'; end if;
  select count(*) into event_count from public.aitronics_org_audit_logs;
  update public.aitronics_org_devices set name = 'Renamed' where id = dev_id;
  if (select count(*) from public.aitronics_org_audit_logs) <> event_count then
    raise exception 'No-op update generated an audit event';
  end if;
  perform public.aitronics_org_issue_mqtt_credential(dev_id, repeat('a', 64), 'emqx');
  if not exists (
    select 1 from public.aitronics_org_audit_logs
    where entity_type = 'mqtt_credential' and action = 'insert'
  ) then raise exception 'Credential record was not audited'; end if;
  if exists (
    select 1 from public.aitronics_org_audit_logs
    where coalesce(old_data::text, '') like '%' || repeat('a', 64) || '%'
       or coalesce(new_data::text, '') like '%' || repeat('a', 64) || '%'
       or coalesce(new_data::text, '') like '%password_hash%'
  ) then raise exception 'Credential hash leaked to audit log'; end if;
  begin
    update public.aitronics_org_devices set status = 'disabled' where id = dev_id;
    raise exception 'Status update unexpectedly permitted';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.aitronics_org_audit_logs (organization_id, entity_type, entity_id, action)
      values (org_id, 'device', dev_id, 'insert');
    raise exception 'User forged an audit event';
  exception when insufficient_privilege then null;
  end;
  perform set_config('test.audit_org', org_id::text, true);
  perform set_config('test.audit_device', dev_id::text, true);
end;
$$;

reset role;
insert into public.aitronics_org_members (organization_id, user_id, role)
values
  (current_setting('test.audit_org')::uuid, '00000000-0000-0000-0000-000000000022', 'viewer'),
  (current_setting('test.audit_org')::uuid, '00000000-0000-0000-0000-000000000024', 'manager');
set local role authenticated;
do $$
declare updated_rows integer;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000022', true);
  if (select count(*) from public.aitronics_org_audit_logs) <> 0 then
    raise exception 'Viewer read audit events';
  end if;
  update public.aitronics_org_devices set name = 'Unauthorized' where id = current_setting('test.audit_device')::uuid;
  get diagnostics updated_rows = row_count;
  if updated_rows <> 0 then raise exception 'Viewer renamed a device'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000024', true);
  update public.aitronics_org_devices set name = 'Manager rename' where id = current_setting('test.audit_device')::uuid;
  get diagnostics updated_rows = row_count;
  if updated_rows <> 1 then raise exception 'Manager could not rename device'; end if;
  if (select count(*) from public.aitronics_org_audit_logs) <> 0 then
    raise exception 'Manager read administrator-only audit events';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000021', true);
  if not exists (
    select 1 from public.aitronics_org_audit_logs
    where entity_type = 'device' and action = 'update'
      and actor_user_id = '00000000-0000-0000-0000-000000000024'
      and new_data->>'name' = 'Manager rename'
  ) then raise exception 'Manager rename was not audited'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000023', true);
  perform public.aitronics_org_create_organization('Other tenant');
  if (select count(*) from public.aitronics_org_audit_logs where organization_id = current_setting('test.audit_org')::uuid) <> 0 then
    raise exception 'Other tenant read audit events';
  end if;
end;
$$;
rollback;
