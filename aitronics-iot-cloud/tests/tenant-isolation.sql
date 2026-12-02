\set ON_ERROR_STOP on
begin;
do $$
begin
  if (select marker from public.organizations) <> 'existing application data'
    or (select marker from public.devices) <> 'existing device data' then
    raise exception 'Existing application data was changed';
  end if;
end;
$$;
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003'),
  ('00000000-0000-0000-0000-000000000004');

insert into public.aitronics_org_approved_users (user_id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003');

set local role authenticated;
do $$
declare
  org_a uuid;
  org_b uuid;
  visible_count integer;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);
  if public.aitronics_org_is_approved() then raise exception 'Unapproved user has access'; end if;
  begin
    perform public.aitronics_org_create_organization('Unauthorized');
    raise exception 'Unapproved organization creation succeeded';
  exception when raise_exception then
    if sqlerrm <> 'Access not approved' then raise; end if;
  end;
  begin
    insert into public.aitronics_org_approved_users (user_id) values ('00000000-0000-0000-0000-000000000004');
    raise exception 'User approved themselves';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
  org_a := public.aitronics_org_create_organization('Organization A');
  insert into public.aitronics_org_devices (organization_id, name, serial_number) values (org_a, 'A device', 'serial-a');

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
  select count(*) into visible_count from public.aitronics_org_organizations;
  if visible_count <> 0 then raise exception 'Another tenant is visible'; end if;
  org_b := public.aitronics_org_create_organization('Organization B');
  insert into public.aitronics_org_devices (organization_id, name, serial_number) values (org_b, 'B device', 'serial-b');
  select count(*) into visible_count from public.aitronics_org_devices where organization_id = org_a;
  if visible_count <> 0 then raise exception 'Another tenant device is visible'; end if;
  begin
    insert into public.aitronics_org_devices (organization_id, name, serial_number) values (org_a, 'Intrusion', 'invalid');
    raise exception 'Cross-tenant insertion unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  select count(*) into visible_count from public.aitronics_org_devices where organization_id = org_b;
  if visible_count <> 1 then raise exception 'Own device is not visible'; end if;
end;
$$;

reset role;
insert into public.aitronics_org_members (organization_id, user_id, role)
select id, '00000000-0000-0000-0000-000000000003', 'viewer'
from public.aitronics_org_organizations where name = 'Organization A';

set local role authenticated;
do $$
declare org_a uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
  select id into org_a from public.aitronics_org_organizations where name = 'Organization A';
  if org_a is null then raise exception 'Viewer cannot see their organization'; end if;
  if (select count(*) from public.aitronics_org_devices where organization_id = org_a) <> 1 then
    raise exception 'Viewer cannot see their device';
  end if;
  begin
    insert into public.aitronics_org_devices (organization_id, name, serial_number) values (org_a, 'Not allowed', 'invalid');
    raise exception 'Viewer insertion unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
update public.aitronics_org_approved_users set deleted_at = now()
where user_id = '00000000-0000-0000-0000-000000000003';
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
  if public.aitronics_org_is_approved() then raise exception 'Revoked user remains approved'; end if;
  if (select count(*) from public.aitronics_org_devices) <> 0 then
    raise exception 'Revoked user can still see devices';
  end if;
end;
$$;
rollback;
