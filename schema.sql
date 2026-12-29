create table profiles(id uuid primary key references auth.users on delete cascade,
  full_name text not null default '', phone text not null default '',
  role text not null default 'customer' check(role in('customer','worker','admin')));
create function new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into profiles values(new.id, coalesce(new.raw_user_meta_data->>'full_name',''),
    coalesce(new.raw_user_meta_data->>'phone',''),
    case when new.raw_user_meta_data->>'role'='worker' then 'worker' else 'customer' end);
  return new;
end $$;
create trigger on_signup after insert on auth.users for each row execute function new_user();
create function is_admin() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from profiles where id=auth.uid() and role='admin') $$;

-- Tuition center (admin only)
create table students(id bigint generated always as identity primary key, name text not null check(name<>''),
  batch text not null, parent_name text not null default '', parent_phone text not null default '',
  reg_fee numeric not null default 0 check(reg_fee>=0), course_fee numeric not null default 0 check(course_fee>=0));
create table attendance(student_id bigint references students on delete cascade, day date not null,
  present boolean not null, primary key(student_id,day));
create table payments(id bigint generated always as identity primary key,
  student_id bigint not null references students on delete restrict,
  kind text not null check(kind in('registration','course')), amount numeric not null check(amount>0),
  paid_on date not null default ((now() at time zone 'Asia/Kolkata')::date));
create view fee_status with (security_invoker=true) as
select s.*, s.reg_fee-coalesce(sum(p.amount) filter(where p.kind='registration'),0) as reg_due,
  s.course_fee-coalesce(sum(p.amount) filter(where p.kind='course'),0) as course_due
from students s left join payments p on p.student_id=s.id group by s.id;

-- Local services
create table categories(id bigint generated always as identity primary key, name text unique not null);
insert into categories(name) values('Electrician'),('Plumber'),('Carpenter'),('Painter'),('AC repair'),('Home cleaning');
create table workers(id uuid primary key default auth.uid() references profiles on delete cascade,
  name text not null, category_id bigint not null references categories, location text not null,
  about text not null default '', rate numeric not null default 0 check(rate>=0),
  available boolean not null default true, approved boolean not null default false);
create table availability(id bigint generated always as identity primary key,
  worker_id uuid not null default auth.uid() references workers on delete cascade,
  weekday int not null check(weekday between 0 and 6), start_time time not null,
  end_time time not null check(end_time>start_time));
create table bookings(id bigint generated always as identity primary key,
  customer_id uuid not null default auth.uid() references profiles,
  worker_id uuid not null references workers, slot timestamptz not null,
  address text not null check(address<>''), customer_name text, customer_phone text,
  status text not null default 'pending' check(status in('pending','accepted','rejected','cancelled','completed')));
create unique index one_booking_per_slot on bookings(worker_id,slot) where status in('pending','accepted');
create table reviews(booking_id bigint primary key references bookings, worker_id uuid references workers,
  rating int not null check(rating between 1 and 5), comment text not null default '');

create function guard_worker() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not is_admin() then
    if tg_op='INSERT' then new.approved:=false; else new.approved:=old.approved; end if;
  end if;
  return new;
end $$;
create trigger guard_worker before insert or update on workers for each row execute function guard_worker();

create function guard_booking() returns trigger language plpgsql security definer set search_path=public as $$
declare t timestamp := new.slot at time zone 'Asia/Kolkata';
begin
  if tg_op='INSERT' then
    if new.slot<=now() then raise exception 'Choose a future date and time'; end if;
    if not exists(select 1 from workers where id=new.worker_id and approved and available) then
      raise exception 'Worker is not available'; end if;
    if exists(select 1 from availability where worker_id=new.worker_id) and not exists(
      select 1 from availability where worker_id=new.worker_id and weekday=extract(dow from t)
      and t::time>=start_time and t::time<end_time) then
      raise exception 'Outside the worker''s hours'; end if;
    new.customer_id:=auth.uid(); new.status:='pending';
    select full_name,phone into new.customer_name,new.customer_phone from profiles where id=auth.uid();
  else
    if (to_jsonb(new)-'status')<>(to_jsonb(old)-'status') then raise exception 'Only status can change'; end if;
    if not coalesce(
      (auth.uid()=old.worker_id and ((old.status='pending' and new.status in('accepted','rejected'))
        or (old.status='accepted' and new.status='completed')))
      or ((auth.uid()=old.customer_id or is_admin()) and old.status in('pending','accepted')
        and new.status='cancelled'), false)
    then raise exception 'That status change is not allowed'; end if;
  end if;
  return new;
end $$;
create trigger guard_booking before insert or update on bookings for each row execute function guard_booking();

do $$ declare t text; begin
  foreach t in array array['profiles','students','attendance','payments','categories','workers','availability','bookings','reviews'] loop
    execute format('alter table %I enable row level security',t);
  end loop;
  foreach t in array array['students','attendance','categories'] loop
    execute format('create policy admin_all on %I to authenticated using(is_admin()) with check(is_admin())',t);
  end loop;
end $$;
create policy read_p on profiles for select to authenticated using(id=auth.uid() or is_admin());
create policy edit_p on profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
revoke update on profiles from anon, authenticated;
grant update(full_name,phone) on profiles to authenticated;
create policy pay_read on payments for select to authenticated using(is_admin());
create policy pay_add on payments for insert to authenticated with check(is_admin());
create policy cat_read on categories for select to authenticated using(true);
create policy w_read on workers for select to authenticated using(approved or id=auth.uid() or is_admin());
create policy w_add on workers for insert to authenticated with check(id=auth.uid()
  and exists(select 1 from profiles where id=auth.uid() and role='worker'));
create policy w_edit on workers for update to authenticated using(id=auth.uid() or is_admin());
create policy a_read on availability for select to authenticated using(true);
create policy a_own on availability to authenticated using(worker_id=auth.uid()) with check(worker_id=auth.uid());
create policy b_read on bookings for select to authenticated using(auth.uid() in(customer_id,worker_id) or is_admin());
create policy b_add on bookings for insert to authenticated with check(customer_id=auth.uid());
create policy b_edit on bookings for update to authenticated using(auth.uid() in(customer_id,worker_id) or is_admin());
create policy r_read on reviews for select to authenticated using(true);
create policy r_add on reviews for insert to authenticated with check(exists(select 1 from bookings b
  where b.id=booking_id and b.worker_id=reviews.worker_id and b.customer_id=auth.uid() and b.status='completed'));
