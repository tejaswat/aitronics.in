insert into public.aitronics_org_organizations (id, name)
values ('00000000-0000-0000-0000-000000000101', 'Webhook test');
insert into public.aitronics_org_devices (id, organization_id, name, serial_number)
values ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000101', 'Device', 'webhook-test');
insert into public.aitronics_org_mqtt_credentials (device_id, username, client_id, password_hash)
values (
  '00000000-0000-0000-0000-000000000102',
  'ait-00000000-0000-0000-0000-000000000103',
  'ait-00000000-0000-0000-0000-000000000102',
  '66d34fba71f8f450f7e45598853e53bfc23bbd129027cbb131a2f4ffd7878cd0'
);
alter role aitronics_test_mqtt_reader login;
grant usage on schema public to aitronics_test_mqtt_reader;
grant execute on function public.aitronics_org_mqtt_lookup(text, text) to aitronics_test_mqtt_reader;
