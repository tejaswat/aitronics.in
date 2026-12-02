\set ON_ERROR_STOP on
\ir ../supabase/migrations/20261207000000_consolidated.sql

insert into auth.users (id) values ('00000000-0000-0000-0000-000000000099');
insert into public.aitronics_org_approved_users (user_id)
values ('00000000-0000-0000-0000-000000000099');

\ir ../supabase/migrations/20261207000000_consolidated.sql

do $$
begin
  if (select count(*) from public.aitronics_org_approved_users
      where user_id = '00000000-0000-0000-0000-000000000099') <> 1 then
    raise exception 'Repeat installation did not preserve existing data';
  end if;
end;
$$;
