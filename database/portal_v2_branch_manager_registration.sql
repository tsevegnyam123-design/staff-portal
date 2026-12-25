-- An authenticated, active manager may register a new BM and explicitly name
-- the branch that BM will manage. Only service_role can invoke this RPC.
-- Staff/SL still use the manager's own branch through the existing employee RPC.
create or replace function public.portal_v2_create_branch_manager(
  p_creator text,
  p_code text,
  p_pin text,
  p_name text,
  p_branch text,
  p_level integer
) returns text
language plpgsql
security definer
set search_path=''
as $$
declare
  creator_row public.portal_v2_accounts%rowtype;
  branch_name text := btrim(p_branch);
begin
  select * into creator_row from public.portal_v2_accounts
  where employee_code=p_creator and access_role='manager' and is_active=true;
  if not found then
    raise exception 'Only an active manager can register a BM';
  end if;

  if p_code is null or p_code !~ '^[0-9]{4,12}$'
     or p_pin is null or p_pin !~ '^[0-9]{4}$'
     or p_name is null or char_length(btrim(p_name)) not between 1 and 120
     or p_branch is null or char_length(branch_name) not between 1 and 50
     or p_level is null or p_level not between 1 and 4 then
    raise exception 'Invalid BM registration input';
  end if;

  insert into public.portal_v2_accounts
    (employee_code,pin_hash,display_name,branch_code,access_role,salary_role,level)
  values
    (p_code,extensions.crypt(p_pin,extensions.gen_salt('bf',12)),
     btrim(p_name),branch_name,'manager','BM',p_level);
  return p_code;
end;
$$;
revoke all on function public.portal_v2_create_branch_manager(text,text,text,text,text,integer)
  from public,anon,authenticated;
grant execute on function public.portal_v2_create_branch_manager(text,text,text,text,text,integer)
  to service_role;
