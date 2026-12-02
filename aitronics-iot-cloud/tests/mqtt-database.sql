\set ON_ERROR_STOP on
begin;
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000011'),
  ('00000000-0000-0000-0000-000000000012');
insert into public.aitronics_org_approved_users (user_id) values
  ('00000000-0000-0000-0000-000000000011'),
  ('00000000-0000-0000-0000-000000000012');
grant usage on schema public to aitronics_test_mqtt_reader;
grant execute on function public.aitronics_org_mqtt_lookup(text, text) to aitronics_test_mqtt_reader;

set local role authenticated;
do $$
declare
  org_id uuid;
  dev_id uuid;
  credential jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000011', true);
  org_id := public.aitronics_org_create_organization('MQTT tenant');
  perform public.aitronics_org_set_broker(org_id, 'mosquitto');
  perform public.aitronics_org_set_broker(org_id, 'emqx');
  insert into public.aitronics_org_devices (organization_id, name, serial_number)
    values (org_id, 'MQTT device', 'mqtt-001') returning id into dev_id;
  credential := public.aitronics_org_issue_mqtt_credential(dev_id, repeat('a', 64), 'emqx');
  perform set_config('test.username', credential->>'username', true);
  perform set_config('test.clientid', credential->>'clientId', true);
  perform set_config('test.device', dev_id::text, true);
  if credential->>'topicPrefix' <> 'tenant/' || org_id::text || '/device/' || dev_id::text then
    raise exception 'Unexpected credential topic';
  end if;
  begin
    perform public.aitronics_org_issue_mqtt_credential(dev_id, repeat('a', 64), 'emqx');
    raise exception 'Duplicate credentials allowed';
  exception when unique_violation then null;
  end;
  begin
    perform public.aitronics_org_set_broker(org_id, 'mosquitto');
    raise exception 'Switched broker with active credentials';
  exception when raise_exception then
    if sqlerrm <> 'Active credentials prevent broker switching' then raise; end if;
  end;
  begin
    perform password_hash from public.aitronics_org_mqtt_credentials;
    raise exception 'User read password hashes';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.aitronics_org_mqtt_lookup(credential->>'username', credential->>'clientId');
    raise exception 'User executed broker lookup';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000012', true);
  begin
    perform public.aitronics_org_issue_mqtt_credential(dev_id, repeat('b', 64), 'emqx');
    raise exception 'Cross-tenant credential issuance allowed';
  exception when raise_exception then
    if sqlerrm <> 'Device not found or permission denied' then raise; end if;
  end;
  begin
    perform public.aitronics_org_set_broker(org_id, 'mosquitto');
    raise exception 'Cross-tenant broker selection allowed';
  exception when raise_exception then
    if sqlerrm <> 'Organization not found or permission denied' then raise; end if;
  end;
end;
$$;

reset role;
set local role aitronics_test_mqtt_reader;
do $$
begin
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), current_setting('test.clientid'))) <> 1 then
    raise exception 'Valid broker lookup failed';
  end if;
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), 'wrong-client')) <> 0 then
    raise exception 'Wrong client ID matched';
  end if;
  begin
    perform * from public.aitronics_org_devices;
    raise exception 'Broker role read device table';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
update public.aitronics_org_mqtt_credentials set deleted_at = now()
  where device_id = current_setting('test.device')::uuid;
set local role aitronics_test_mqtt_reader;
do $$
begin
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), current_setting('test.clientid'))) <> 0 then
    raise exception 'Revoked credential still authenticates';
  end if;
end;
$$;
reset role;
set local role authenticated;
do $$
declare
  org_id uuid;
  credential jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000011', true);
  select organization_id into org_id from public.aitronics_org_devices where id = current_setting('test.device')::uuid;
  perform public.aitronics_org_set_broker(org_id, 'mosquitto');
  begin
    perform public.aitronics_org_issue_mqtt_credential(current_setting('test.device')::uuid, repeat('b', 64), 'emqx');
    raise exception 'Stale broker selection accepted';
  exception when raise_exception then
    if sqlerrm <> 'Broker selection changed' then raise; end if;
  end;
  credential := public.aitronics_org_issue_mqtt_credential(current_setting('test.device')::uuid, repeat('b', 64), 'mosquitto');
  if credential->>'broker' <> 'mosquitto' then raise exception 'Incorrect selected broker'; end if;
  perform set_config('test.username', credential->>'username', true);
  perform set_config('test.clientid', credential->>'clientId', true);
end;
$$;
reset role;
set local role aitronics_test_mqtt_reader;
do $$
begin
  if (select count(*) from public.aitronics_org_mqtt_lookup(current_setting('test.username'), current_setting('test.clientid'))) <> 0 then
    raise exception 'Mosquitto credential accepted by EMQX lookup';
  end if;
end;
$$;
rollback;
