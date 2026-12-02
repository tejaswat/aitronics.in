\set ON_ERROR_STOP on
begin;
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000021'),
  ('00000000-0000-0000-0000-000000000022'),
  ('00000000-0000-0000-0000-000000000023');
insert into public.aitronics_org_approved_users (user_id) values
  ('00000000-0000-0000-0000-000000000021'),
  ('00000000-0000-0000-0000-000000000022');
insert into public.aitronics_org_platform_admins (user_id) values
  ('00000000-0000-0000-0000-000000000021');
grant usage on schema public to aitronics_test_mqtt_reader;
grant execute on function public.aitronics_org_mqtt_lookup(text, text) to aitronics_test_mqtt_reader;

set local role authenticated;
do $$
declare org_id uuid; device_id uuid; credential jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000022', true);
  org_id := public.aitronics_org_create_organization('Private tenant');
  insert into public.aitronics_org_devices (organization_id, name, serial_number)
    values (org_id, 'Device', 'one') returning id into device_id;
  credential := public.aitronics_org_issue_mqtt_credential(device_id, repeat('a', 64), 'emqx');
  perform set_config('test.username', credential->>'username', true);
  perform set_config('test.clientid', credential->>'clientId', true);
  perform set_config('test.org', org_id::text, true);
  begin
    perform public.aitronics_org_set_provider_availability('emqx', false);
    raise exception 'Non-admin changed provider availability';
  exception when raise_exception then
    if sqlerrm <> 'Platform administrator required' then raise; end if;
  end;
  begin
    perform public.aitronics_org_set_platform_admin('00000000-0000-0000-0000-000000000022', true);
    raise exception 'Non-admin granted platform admin';
  exception when raise_exception then
    if sqlerrm <> 'Platform administrator required' then raise; end if;
  end;
  begin
    perform public.aitronics_org_set_user_approval('00000000-0000-0000-0000-000000000023', true);
    raise exception 'Non-admin approved a user';
  exception when raise_exception then
    if sqlerrm <> 'Platform administrator required' then raise; end if;
  end;
  begin
    insert into public.aitronics_org_platform_admins (user_id)
      values ('00000000-0000-0000-0000-000000000022');
    raise exception 'Direct platform admin insertion allowed';
  exception when insufficient_privilege then null;
  end;
  if (select count(*) from public.aitronics_org_approved_users) <> 0 then raise exception 'Non-admin read approval records'; end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000021', true);
  if not public.aitronics_org_is_platform_admin() then raise exception 'Admin not recognized'; end if;
  if (select count(*) from public.aitronics_org_devices where organization_id = org_id) <> 0 then
    raise exception 'Platform admin bypassed tenant isolation';
  end if;
  perform public.aitronics_org_set_user_approval('00000000-0000-0000-0000-000000000023', true);
  perform public.aitronics_org_set_platform_admin('00000000-0000-0000-0000-000000000023', true);
  begin
    perform public.aitronics_org_set_user_approval('00000000-0000-0000-0000-000000000023', false);
    raise exception 'Active administrator revoked';
  exception when raise_exception then
    if sqlerrm <> 'Remove platform administrator role before revoking access' then raise; end if;
  end;
  begin
    perform public.aitronics_org_set_platform_admin('00000000-0000-0000-0000-000000000021', false);
    raise exception 'Administrator removed own role';
  exception when raise_exception then
    if sqlerrm <> 'Cannot remove your own platform administrator role' then raise; end if;
  end;
  perform public.aitronics_org_set_platform_admin('00000000-0000-0000-0000-000000000023', false);
  perform public.aitronics_org_set_user_approval('00000000-0000-0000-0000-000000000023', false);
  perform public.aitronics_org_set_provider_availability('emqx', false);

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000022', true);
  insert into public.aitronics_org_devices (organization_id, name, serial_number)
    values (org_id, 'Second device', 'two') returning id into device_id;
  begin
    perform public.aitronics_org_issue_mqtt_credential(device_id, repeat('a', 64), 'emqx');
    raise exception 'Disabled provider issued credential';
  exception when raise_exception then
    if sqlerrm <> 'Broker provider disabled by platform' then raise; end if;
  end;
  begin
    perform public.aitronics_org_set_broker(org_id, 'emqx');
    raise exception 'Disabled provider selected';
  exception when raise_exception then
    if sqlerrm <> 'Broker provider disabled by platform' then raise; end if;
  end;
  org_id := public.aitronics_org_create_organization('New tenant');
  if (select broker_provider from public.aitronics_org_organizations where id = org_id) <> 'mosquitto' then
    raise exception 'New tenant did not select enabled provider';
  end if;
end;
$$;
reset role;
set local role aitronics_test_mqtt_reader;
do $$
begin
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), current_setting('test.clientid'))) <> 1 then
    raise exception 'Existing credential stopped working when provider disabled';
  end if;
end;
$$;
reset role;
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000021', true);
  perform public.aitronics_org_set_provider_availability('mosquitto', false);
  begin
    perform public.aitronics_org_create_organization('No broker');
    raise exception 'Organization created without enabled provider';
  exception when raise_exception then
    if sqlerrm <> 'No broker provider is enabled' then raise; end if;
  end;
  if (select count(*) from public.aitronics_org_platform_audit) <> 6 then raise exception 'Unexpected platform audit events'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000023', true);
  if public.aitronics_org_is_platform_admin() then raise exception 'Removed admin retains role'; end if;
end;
$$;
rollback;
