\set ON_ERROR_STOP on
begin;
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000031'),
  ('00000000-0000-0000-0000-000000000032');
insert into public.aitronics_org_approved_users (user_id) values
  ('00000000-0000-0000-0000-000000000031'),
  ('00000000-0000-0000-0000-000000000032');
insert into public.aitronics_org_platform_admins (user_id)
  values ('00000000-0000-0000-0000-000000000031');
grant usage on schema public to aitronics_test_mqtt_reader;
grant execute on function public.aitronics_org_mqtt_lookup(text, text) to aitronics_test_mqtt_reader;

set local role authenticated;
do $$
declare org_id uuid; device_id uuid; credential jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000032', true);
  org_id := public.aitronics_org_create_organization('Lifecycle tenant');
  insert into public.aitronics_org_devices (organization_id, name, serial_number)
    values (org_id, 'Device', 'one') returning id into device_id;
  credential := public.aitronics_org_issue_mqtt_credential(device_id, repeat('a', 64), 'emqx');
  perform set_config('test.org', org_id::text, true);
  perform set_config('test.device', device_id::text, true);
  perform set_config('test.username', credential->>'username', true);
  perform set_config('test.clientid', credential->>'clientId', true);
  begin
    perform public.aitronics_org_set_organization_suspended(org_id, true);
    raise exception 'Non-admin suspended an organization';
  exception when raise_exception then
    if sqlerrm <> 'Platform administrator required' then raise; end if;
  end;
  begin
    perform * from public.aitronics_org_list_platform_organizations(null);
    raise exception 'Non-admin accessed organization directory';
  exception when raise_exception then
    if sqlerrm <> 'Platform administrator required' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000031', true);
  if (select count(*) from public.aitronics_org_list_platform_organizations(null) where id = org_id) <> 1 then
    raise exception 'Platform directory missing organization';
  end if;
  if (select count(*) from public.aitronics_org_list_platform_organizations(org_id)) <> 0 then
    raise exception 'Directory cursor returned an earlier organization';
  end if;
  if (select count(*) from public.aitronics_org_devices where organization_id = org_id) <> 0 then
    raise exception 'Platform directory bypassed device isolation';
  end if;
  perform public.aitronics_org_set_organization_suspended(org_id, true);
  if (select platform_suspended_at from public.aitronics_org_list_platform_organizations(null) where id = org_id) is null then
    raise exception 'Directory did not show suspension';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000032', true);
  if public.aitronics_org_is_member(org_id) or (select count(*) from public.aitronics_org_devices where organization_id = org_id) <> 0 then
    raise exception 'Suspended tenant retained app access';
  end if;
  begin
    perform public.aitronics_org_issue_mqtt_credential(device_id, repeat('b', 64), 'emqx');
    raise exception 'Suspended tenant issued credential';
  exception when raise_exception then
    if sqlerrm <> 'Device not found or permission denied' then raise; end if;
  end;
  begin
    insert into public.aitronics_org_devices (organization_id, name, serial_number) values (org_id, 'blocked', 'two');
    raise exception 'Suspended tenant created device';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
set local role aitronics_test_mqtt_reader;
do $$
begin
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), current_setting('test.clientid'))) <> 1 then
    raise exception 'Suspension unexpectedly revoked existing broker credentials';
  end if;
end;
$$;
reset role;
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000031', true);
  perform public.aitronics_org_set_organization_suspended(current_setting('test.org')::uuid, false);
  if (select count(*) from public.aitronics_org_platform_audit where action in ('organization.suspended', 'organization.reactivated')) <> 2 then
    raise exception 'Lifecycle audit events missing';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000032', true);
  if not public.aitronics_org_is_member(current_setting('test.org')::uuid) then raise exception 'Reactivation failed'; end if;
end;
$$;
rollback;
