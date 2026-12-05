-- Attendance deadline: exactly 24 hours after the real check-in timestamp.
-- This replaces the old next-day 01:00 Asia/Ulaanbaatar cutoff.
-- Only open rows are migrated. Previously completed or auto_missing_out
-- entries are historical records and are deliberately left unchanged.
-- The existing 5-minute cron uses auto_due_at and needs no rescheduling.
update public.portal_v2_attendance
   set auto_due_at = check_in_at + interval '24 hours'
 where status = 'open'
   and auto_due_at is distinct from check_in_at + interval '24 hours';

-- Compatibility clock endpoints, so none retain the legacy 01:00 behavior.
create or replace function public.portal_v2_attendance_clock(
  p_employee text, p_action text,
  p_lat double precision, p_lng double precision,
  p_accuracy double precision
) returns public.portal_v2_attendance
language plpgsql security invoker set search_path=''
as $$
declare
  worker public.portal_v2_accounts%rowtype;
  loc public.portal_v2_attendance_sites%rowtype;
  current_row public.portal_v2_attendance%rowtype;
  distance_m double precision;
  submitted_at timestamptz;
  local_work_date date;
  cutoff_at timestamptz;
begin
  if p_action not in ('in','out') then raise exception 'Unsupported attendance action'; end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90
     or p_lng not between -180 and 180 or p_accuracy is null
     or p_accuracy <= 0 or p_accuracy > 100 then
    raise exception 'A precise (100m or better) location fix is required';
  end if;
  select * into worker from public.portal_v2_accounts
    where employee_code=p_employee and is_active=true;
  if not found then raise exception 'Active employee not found'; end if;
  select * into loc from public.portal_v2_attendance_sites
    where branch_code=worker.branch_code;
  if not found then raise exception 'Branch location has not been configured'; end if;
  distance_m:=2*6371000*asin(least(1,sqrt(
    power(sin(radians(p_lat-loc.latitude)/2),2)
    +cos(radians(loc.latitude))*cos(radians(p_lat))
      *power(sin(radians(p_lng-loc.longitude)/2),2)
  )));
  if distance_m > loc.radius_m then
    raise exception 'Outside permitted attendance location';
  end if;

  -- Serialize clock actions per employee, including simultaneous devices.
  perform 1 from public.portal_v2_accounts where employee_code=p_employee for update;
  perform public.portal_v2_attendance_auto_close();
  select * into current_row from public.portal_v2_attendance
   where employee_code=p_employee and status='open'
   for update;
  submitted_at := clock_timestamp();

  if p_action='in' then
    if current_row.id is not null then
      raise exception 'You have already checked in';
    end if;
    local_work_date := (submitted_at at time zone 'Asia/Ulaanbaatar')::date;
    cutoff_at := submitted_at + interval '24 hours';
    insert into public.portal_v2_attendance
      (employee_code,work_date,check_in_at,auto_due_at,status,check_in_accuracy_m)
    values (p_employee,local_work_date,submitted_at,cutoff_at,'open',p_accuracy)
    returning * into current_row;
  else
    if current_row.id is null then
      raise exception 'No active check-in found';
    end if;
    if submitted_at >= current_row.auto_due_at then
      perform public.portal_v2_attendance_auto_close();
      raise exception 'Checkout cutoff passed; entry marked for review';
    end if;
    update public.portal_v2_attendance
       set check_out_at=submitted_at,status='completed',
           check_out_accuracy_m=p_accuracy
     where id=current_row.id returning * into current_row;
  end if;
  return current_row;
end;
$$;



create or replace function public.portal_v2_attendance_clock_wifi(
  p_employee text, p_action text
) returns public.portal_v2_attendance
language plpgsql security invoker set search_path=''
as $$
declare
  worker public.portal_v2_accounts%rowtype;
  current_row public.portal_v2_attendance%rowtype;
  submitted_at timestamptz;
  local_work_date date;
  cutoff_at timestamptz;
begin
  if p_action is null or p_action not in ('in','out') then
    raise exception 'Unsupported attendance action';
  end if;

  -- Serialize concurrent tabs and devices.
  select * into worker from public.portal_v2_accounts
   where employee_code=p_employee and is_active=true for update;
  if not found then raise exception 'Active employee not found'; end if;
  if not exists (
    select 1 from public.portal_v2_attendance_allowed_ips
    where branch_code=worker.branch_code
  ) then raise exception 'Approved Wi-Fi not configured'; end if;

  perform public.portal_v2_attendance_auto_close();
  select * into current_row from public.portal_v2_attendance
   where employee_code=p_employee and status='open' for update;
  submitted_at:=clock_timestamp();

  if p_action='in' then
    if current_row.id is not null then raise exception 'You have already checked in'; end if;
    local_work_date := (submitted_at at time zone 'Asia/Ulaanbaatar')::date;
    cutoff_at := submitted_at + interval '24 hours';
    insert into public.portal_v2_attendance
      (employee_code,work_date,check_in_at,auto_due_at,status)
    values (p_employee,local_work_date,submitted_at,cutoff_at,'open')
    returning * into current_row;
  else
    if current_row.id is null then raise exception 'No active check-in found'; end if;
    if submitted_at >= current_row.auto_due_at then
      perform public.portal_v2_attendance_auto_close();
      raise exception 'Checkout cutoff passed; entry marked for review';
    end if;
    update public.portal_v2_attendance
       set check_out_at=submitted_at,status='completed'
    where id=current_row.id returning * into current_row;
  end if;
  return current_row;
end;
$$;


create or replace function public.portal_v2_attendance_clock_wifi_device(
  p_employee text, p_action text, p_device text
) returns public.portal_v2_attendance
language plpgsql security invoker set search_path=''
as $$
declare
  worker public.portal_v2_accounts%rowtype;
  current_row public.portal_v2_attendance%rowtype;
  submitted_at timestamptz;
  local_work_date date;
  cutoff_at timestamptz;
begin
  if p_device is null or length(trim(p_device)) = 0 or length(p_device)>120 then
    raise exception 'Invalid device label';
  end if;
  if p_action is null or p_action not in ('in','out') then
    raise exception 'Unsupported attendance action';
  end if;

  -- Serialize concurrent tabs and devices.
  select * into worker from public.portal_v2_accounts
   where employee_code=p_employee and is_active=true for update;
  if not found then raise exception 'Active employee not found'; end if;
  if not exists (
    select 1 from public.portal_v2_attendance_allowed_ips
    where branch_code=worker.branch_code
  ) then raise exception 'Approved Wi-Fi not configured'; end if;

  perform public.portal_v2_attendance_auto_close();
  select * into current_row from public.portal_v2_attendance
   where employee_code=p_employee and status='open' for update;
  submitted_at:=clock_timestamp();

  if p_action='in' then
    if current_row.id is not null then raise exception 'You have already checked in'; end if;
    local_work_date := (submitted_at at time zone 'Asia/Ulaanbaatar')::date;
    cutoff_at := submitted_at + interval '24 hours';
    insert into public.portal_v2_attendance
      (employee_code,work_date,check_in_at,auto_due_at,status,check_in_device)
    values (p_employee,local_work_date,submitted_at,cutoff_at,'open',p_device)
    returning * into current_row;
  else
    if current_row.id is null then raise exception 'No active check-in found'; end if;
    if submitted_at >= current_row.auto_due_at then
      perform public.portal_v2_attendance_auto_close();
      raise exception 'Checkout cutoff passed; entry marked for review';
    end if;
    update public.portal_v2_attendance
       set check_out_at=submitted_at,status='completed',check_out_device=p_device
    where id=current_row.id returning * into current_row;
  end if;
  return current_row;
end;
$$;


