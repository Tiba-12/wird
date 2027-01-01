-- ============================================================
-- وِرْد — منصة متابعة المقرأة (جداول مستقلة بادئة mq_)
-- الأدوار: owner (صاحب المشروع) / teacher (شيخ) / student (طالب، مؤجل)
-- شغّل الملف ده كامل في Supabase → SQL Editor
-- ============================================================

-- المجموعات: كل شيخ له مجموعة أو أكتر
create table if not exists mq_groups (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  teacher_id uuid references auth.users(id) on delete set null,
  level      text,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- الأشخاص
create table if not exists mq_people (
  id         uuid primary key references auth.users(id) on delete cascade,
  role       text not null default 'student' check (role in ('owner','teacher','student')),
  full_name  text not null,
  email      text,
  phone      text,
  group_id   uuid references mq_groups(id) on delete set null,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- الطلاب ممكن يكونوا من غير حساب دخول: جدول مستقل للطلاب
create table if not exists mq_students (
  id         uuid primary key default gen_random_uuid(),
  full_name  text not null,
  group_id   uuid references mq_groups(id) on delete cascade,
  user_id    uuid references auth.users(id) on delete set null,
  juz        int,          -- الجزء الحالي
  surah      int,          -- السورة الحالية (رقمها ١..١١٤)
  ayah       int,          -- الآية الحالية
  page       int,          -- صفحة المصحف المقابلة (١..٦٠٤)
  notes      text,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- تسجيل الجلسة: الأحد والأربعاء
create table if not exists mq_records (
  id             uuid primary key default gen_random_uuid(),
  session_date   date not null,
  student_id     uuid not null references mq_students(id) on delete cascade,
  teacher_id     uuid not null references auth.users(id) on delete cascade,
  attendance     text not null default 'present' check (attendance in ('present','absent','excused')),
  hifz_score     numeric(3,1),   -- /٦
  att_score      numeric(3,1),   -- /٢
  behavior_score numeric(3,1),   -- /٢
  memorized      text,           -- إيه اللي حفظه
  juz int, surah int, ayah int, page int,
  wird_pages     numeric(4,1),   -- ورد اليوم بالصفحات
  notes          text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (student_id, session_date)
);
create index if not exists mq_records_teacher_idx on mq_records (teacher_id, session_date desc);
create index if not exists mq_records_student_idx on mq_records (student_id, session_date desc);

create table if not exists mq_settings (k text primary key, v text);

-- دوال مساعدة
create or replace function mq_is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from mq_people where id = auth.uid() and role = 'owner');
$$;

create or replace function mq_teaches_group(g uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from mq_groups where id = g and teacher_id = auth.uid());
$$;

alter table mq_groups   enable row level security;
alter table mq_people   enable row level security;
alter table mq_students enable row level security;
alter table mq_records  enable row level security;
alter table mq_settings enable row level security;

-- مجموعات
drop policy if exists mq_groups_owner on mq_groups;
create policy mq_groups_owner on mq_groups for all using (mq_is_owner()) with check (mq_is_owner());
drop policy if exists mq_groups_teacher on mq_groups;
create policy mq_groups_teacher on mq_groups for select using (teacher_id = auth.uid());

-- أشخاص
drop policy if exists mq_people_self on mq_people;
create policy mq_people_self on mq_people for select using (id = auth.uid());
drop policy if exists mq_people_owner on mq_people;
create policy mq_people_owner on mq_people for all using (mq_is_owner()) with check (mq_is_owner());

-- طلاب
drop policy if exists mq_students_read on mq_students;
create policy mq_students_read on mq_students for select
  using (mq_is_owner() or mq_teaches_group(group_id) or user_id = auth.uid());
drop policy if exists mq_students_write on mq_students;
create policy mq_students_write on mq_students for all
  using (mq_is_owner() or mq_teaches_group(group_id))
  with check (mq_is_owner() or mq_teaches_group(group_id));

-- سجلات
drop policy if exists mq_records_rw on mq_records;
create policy mq_records_rw on mq_records for all
  using (mq_is_owner() or teacher_id = auth.uid())
  with check (mq_is_owner() or teacher_id = auth.uid());
drop policy if exists mq_records_student_read on mq_records;
create policy mq_records_student_read on mq_records for select
  using (exists (select 1 from mq_students s where s.id = student_id and s.user_id = auth.uid()));

-- إعدادات
drop policy if exists mq_settings_read on mq_settings;
create policy mq_settings_read on mq_settings for select using (auth.uid() is not null);
drop policy if exists mq_settings_owner on mq_settings;
create policy mq_settings_owner on mq_settings for all using (mq_is_owner()) with check (mq_is_owner());

insert into mq_settings (k, v) values ('reminder_time','18:20') on conflict (k) do nothing;

-- صاحب المشروع
insert into mq_people (id, role, full_name, email)
select u.id, 'owner', coalesce(u.raw_user_meta_data->>'full_name','علاء علي'), u.email
from auth.users u where u.email = 'alaa.ali133445@gmail.com'
on conflict (id) do update set role = 'owner';

-- أي مستخدم جديد يدخل كشيخ افتراضيًا (المالك يظبط الأدوار من اللوحة)
create or replace function mq_handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into mq_people (id, role, full_name, email)
  values (new.id,
          coalesce(new.raw_user_meta_data->>'mq_role','teacher'),
          coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email,'@',1)),
          new.email)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists mq_on_auth_user on auth.users;
create trigger mq_on_auth_user after insert on auth.users
  for each row execute function mq_handle_new_user();

-- ===== تسجيل المعلم بنفسه + قبول الأدمن =====
alter table mq_records add column if not exists recorded_by text;
drop function if exists mq_update_teacher(uuid,text,text,uuid,boolean);
alter table mq_people add column if not exists status text not null default 'active';
alter table mq_people add column if not exists requested_group uuid;
alter table mq_people add column if not exists created_at timestamptz not null default now();

create or replace function mq_norm_name(t text) returns text
language sql immutable as $$
  select lower(regexp_replace(btrim(coalesce(t,'')), '\s+', ' ', 'g'));
$$;

-- اسم الدخول -> الإيميل الداخلي (يُستخدم قبل تسجيل الدخول)
create or replace function mq_login_email(p_name text) returns text
language sql stable security definer set search_path = public as $$
  select email from mq_people
  where status <> 'rejected'
    and (mq_norm_name(full_name) = mq_norm_name(p_name)
         or lower(email) = lower(btrim(coalesce(p_name,''))))
  order by (lower(email) = lower(btrim(coalesce(p_name,'')))) desc, (status = 'active') desc
  limit 1;
$$;
revoke all on function mq_login_email(text) from public;
grant execute on function mq_login_email(text) to anon, authenticated;

-- كل الحسابات اللي تطابق الاسم أو الإيميل (الاسم ممكن يتكرر: علاء علي مثلاً)
create or replace function mq_login_emails(p_name text) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(email order by (lower(email) = lower(btrim(coalesce(p_name,'')))) desc, (status='active') desc), '{}'::text[])
  from mq_people
  where status <> 'rejected'
    and (mq_norm_name(full_name) = mq_norm_name(p_name)
         or lower(email) = lower(btrim(coalesce(p_name,''))));
$$;
revoke all on function mq_login_emails(text) from public;
grant execute on function mq_login_emails(text) to anon, authenticated;

-- قائمة المجموعات للعامة (لاختيار المجموعة وقت التسجيل)
drop function if exists mq_groups_public();
create or replace function mq_groups_public()
returns table(id uuid, name text, level text, teacher_name text)
language sql stable security definer set search_path = public as $$
  select g.id, g.name, g.level,
         (select p.full_name from mq_people p where p.id = g.teacher_id)
  from mq_groups g
  order by nullif(regexp_replace(g.name, '\D', '', 'g'), '')::int nulls last, g.name;
$$;
revoke all on function mq_groups_public() from public;
grant execute on function mq_groups_public() to anon, authenticated;

-- كل الحسابات اللي تطابق الاسم أو الإيميل (الاسم ممكن يتكرر: علاء علي مثلاً)
create or replace function mq_login_emails(p_name text) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(email order by (lower(email) = lower(btrim(coalesce(p_name,'')))) desc, (status='active') desc), '{}'::text[])
  from mq_people
  where status <> 'rejected'
    and (mq_norm_name(full_name) = mq_norm_name(p_name)
         or lower(email) = lower(btrim(coalesce(p_name,''))));
$$;
revoke all on function mq_login_emails(text) from public;
grant execute on function mq_login_emails(text) to anon, authenticated;

-- قائمة المجموعات للعامة (لاختيار المجموعة وقت التسجيل)
create or replace function mq_groups_public()
returns table(id uuid, name text, level text)
language sql stable security definer set search_path = public as $$
  select id, name, level from mq_groups
  order by nullif(regexp_replace(name, '\D', '', 'g'), '')::int nulls last, name;
$$;
revoke all on function mq_groups_public() from public;
grant execute on function mq_groups_public() to anon, authenticated;

-- تسجيل معلم جديد: اسمه + كلمة سر، وحسابه يقف مستني قبول الأدمن
create or replace function mq_register_teacher(p_name text, p_password text, p_group uuid default null)
returns json language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); mail text; nm text;
begin
  nm := btrim(coalesce(p_name,''));
  if length(nm) < 3 then return json_build_object('error','اكتب اسمك بالكامل'); end if;
  if length(coalesce(p_password,'')) < 6 then return json_build_object('error','كلمة السر 6 حروف على الأقل'); end if;
  if exists (select 1 from mq_people where mq_norm_name(full_name) = mq_norm_name(nm)) then
    return json_build_object('error','الاسم ده مسجل قبل كده. اكتب اسمك بالكامل زي ما هو في الشيت.');
  end if;
  mail := 'u' || substr(replace(gen_random_uuid()::text,'-',''),1,12) || '@maqraa.local';
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
                          created_at, updated_at, raw_app_meta_data, raw_user_meta_data,
                          confirmation_token, recovery_token, email_change_token_new, email_change)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', mail,
          crypt(p_password, gen_salt('bf')), now(), now(), now(),
          '{"provider":"email","providers":["email"]}'::jsonb,
          jsonb_build_object('full_name', nm, 'mq_role','teacher'),
          '', '', '', '');
  insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (gen_random_uuid(), uid, mail, jsonb_build_object('sub', uid::text, 'email', mail), 'email', now(), now(), now());
  update mq_people set role='teacher', full_name=nm, email=mail, status='pending', requested_group=p_group where id=uid;
  return json_build_object('ok', true, 'email', mail, 'id', uid);
end $$;
revoke all on function mq_register_teacher(text,text,uuid) from public;
grant execute on function mq_register_teacher(text,text,uuid) to anon, authenticated;

-- قبول معلم من لوحة المالك + تحديد مجموعته
create or replace function mq_approve_teacher(p_id uuid, p_group uuid default null)
returns json language plpgsql security definer set search_path = public as $$
begin
  if not mq_is_owner() then return json_build_object('error','not_owner'); end if;
  update mq_people set status='active', must_change=false where id = p_id and role <> 'owner';
  if p_group is not null then
    update mq_groups set teacher_id = null where teacher_id = p_id and id <> p_group;
    update mq_groups set teacher_id = p_id where id = p_group;
  end if;
  return json_build_object('ok', true);
end $$;
revoke all on function mq_approve_teacher(uuid,uuid) from public;
grant execute on function mq_approve_teacher(uuid,uuid) to authenticated;

-- رفض طلب معلم
create or replace function mq_reject_teacher(p_id uuid)
returns json language plpgsql security definer set search_path = public, auth as $$
begin
  if not mq_is_owner() then return json_build_object('error','not_owner'); end if;
  if exists (select 1 from mq_people where id = p_id and role = 'owner') then
    return json_build_object('error','مش ممكن');
  end if;
  update mq_groups set teacher_id = null where teacher_id = p_id;
  delete from mq_people where id = p_id;
  delete from auth.users where id = p_id;
  return json_build_object('ok', true);
end $$;
revoke all on function mq_reject_teacher(uuid) from public;
grant execute on function mq_reject_teacher(uuid) to authenticated;

-- تعديل بيانات المعلم من لوحة المالك (الاسم والمجموعة)
create or replace function mq_update_teacher(p_id uuid, p_full_name text, p_group uuid, p_clear_group boolean default false)
returns json language plpgsql security definer set search_path = public as $$
begin
  if not mq_is_owner() then return json_build_object('error','not_owner'); end if;
  if coalesce(btrim(p_full_name),'') <> '' then
    update mq_people set full_name = btrim(p_full_name) where id = p_id;
  end if;
  if coalesce(p_clear_group,false) then
    update mq_groups set teacher_id = null where teacher_id = p_id;
  elsif p_group is not null then
    update mq_groups set teacher_id = null where teacher_id = p_id and id <> p_group;
    update mq_groups set teacher_id = p_id where id = p_group;
  end if;
  return json_build_object('ok', true);
end $$;
revoke all on function mq_update_teacher(uuid,text,uuid,boolean) from public;
grant execute on function mq_update_teacher(uuid,text,uuid,boolean) to authenticated;
