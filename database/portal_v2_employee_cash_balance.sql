-- Lifetime net discrepancy total for the currently authenticated employee.
-- API derives employee code from the server-side session, never from caller input.
-- Positive entries add, negative adjustments reduce. No salary deduction implied.
create or replace function public.portal_v2_employee_cash_balance(p_employee_code text)
returns text language sql stable security invoker set search_path=''
as $$
  select coalesce(sum(c.amount_mnt),0)::text
  from public.portal_v2_cash c
  where c.employee_code=p_employee_code;
$$;
revoke all on function public.portal_v2_employee_cash_balance(text) from public,anon,authenticated;
grant execute on function public.portal_v2_employee_cash_balance(text) to service_role;
