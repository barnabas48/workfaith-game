-- ============================================================================
-- WORK & FAITH — Migration 0002 v2: Authentikasi moderator via database function
-- TANPA pgcrypto: memanfaatkan sha256(), md5() dan gen_random_uuid() bawaan
-- PostgreSQL 13+ (teruji di Supabase). Aman dijalankan ulang (idempoten).
-- ============================================================================

alter table public.moderators add column if not exists signing_key text;

-- ---------------------------------------------------------------------------
-- Seeder baris moderator pertama (password diisi lewat set_moderator_password)
-- ---------------------------------------------------------------------------
insert into public.moderators (name)
values ('moderator-utama')
on conflict (name) do nothing;

-- ---------------------------------------------------------------------------
-- mod_login(p_password) → { token, expires_at } | { error }
-- Token: `${issued}.${exp}.${md5(signing_key + issued + '.' + exp)}`
-- ---------------------------------------------------------------------------
create or replace function public.mod_login(p_password text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_mod     public.moderators;
  v_issued  bigint := extract(epoch from now())::bigint;
  v_exp     bigint := extract(epoch from now() + interval '12 hours')::bigint;
  v_sig     text;
begin
  if p_password is null or length(p_password) = 0 then
    return json_build_object('error', 'Password wajib diisi.', 'code', 'missing_password');
  end if;

  select * into v_mod from public.moderators order by created_at limit 1;
  if v_mod is null then
    return json_build_object('error', 'Moderator belum terdaftar. Jalankan langkah seeding.', 'code', 'no_moderator');
  end if;

  if coalesce(v_mod.password_hash, '') = '' or coalesce(v_mod.signing_key, '') = '' then
    return json_build_object('error', 'Password moderator belum diatur. Jalankan set_moderator_password() di SQL Editor.', 'code', 'not_configured');
  end if;

  -- sha256() core PostgreSQL (tanpa pgcrypto)
  if v_mod.password_hash <> encode(sha256(convert_to(p_password, 'UTF8')), 'hex') then
    return json_build_object('error', 'Password salah.', 'code', 'bad_password');
  end if;

  v_sig := md5(v_mod.signing_key || v_issued::text || '.' || v_exp::text);

  return json_build_object(
    'token',
    v_issued::text || '.' || v_exp::text || '.' || v_sig,
    'expires_at', to_timestamp(v_exp)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_verify(p_token) → boolean — gating untuk fungsi admin M3+ (phase/lock/scoring)
-- ---------------------------------------------------------------------------
create or replace function public.mod_verify(p_token text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_mod    public.moderators;
  v_parts  text[];
  v_issued bigint;
  v_exp    bigint;
begin
  if p_token is null then return false; end if;
  v_parts := regexp_split_to_array(p_token, '\.');
  if coalesce(array_length(v_parts, 1), 0) <> 3 then return false; end if;

  v_issued := v_parts[1]::bigint;
  v_exp    := v_parts[2]::bigint;

  -- kedaluwarsa & usia maksimum token 3 hari
  if v_exp <= extract(epoch from now())::bigint then return false; end if;
  if v_issued < extract(epoch from now())::bigint - 259200 then return false; end if;

  select * into v_mod from public.moderators order by created_at limit 1;
  if v_mod is null or coalesce(v_mod.signing_key, '') = '' then return false; end if;

  return v_parts[3] = md5(v_mod.signing_key || v_issued::text || '.' || v_exp::text);
exception when others then
  return false;
end;
$$;

-- ---------------------------------------------------------------------------
-- set_moderator_password(p_password) — set / reset password moderator.
-- signing_key selalu di-rotate → token lama otomatis tidak valid.
-- ---------------------------------------------------------------------------
create or replace function public.set_moderator_password(p_password text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_password is null or length(p_password) < 8 then
    raise exception 'Password minimal 8 karakter.';
  end if;

  update public.moderators
  set password_hash = encode(sha256(convert_to(p_password, 'UTF8')), 'hex'),
      signing_key   = replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
  where name = 'moderator-utama';

  if not found then
    insert into public.moderators (name, password_hash, signing_key)
    values (
      'moderator-utama',
      encode(sha256(convert_to(p_password, 'UTF8')), 'hex'),
      replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
    );
  end if;
end;
$$;

revoke execute on function public.set_moderator_password from anon, authenticated;
revoke execute on function public.mod_login from anon, authenticated;
revoke execute on function public.mod_verify from anon, authenticated;
grant execute on function public.mod_login to anon;
grant execute on function public.mod_verify to anon;
