create role anon;
create role authenticated;
create role aitronics_test_mqtt_reader;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

create table public.organizations (marker text);
insert into public.organizations values ('existing application data');
create table public.devices (marker text);
insert into public.devices values ('existing device data');
