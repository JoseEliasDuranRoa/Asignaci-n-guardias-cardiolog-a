-- =====================================================================
-- 03 · Plazos para poner bloqueos + vínculo automático por email
-- Pegar entero en Supabase → SQL Editor → Run. Se puede repetir.
--
--   · El admin fija, para cada mes, hasta cuándo pueden los residentes
--     marcar sus vacaciones y bloqueos. Puede dar más plazo a uno solo.
--   · Pasado el plazo, el servidor rechaza los cambios del residente
--     (el admin siempre puede).
--   · Si el admin apunta el email de un residente, la cuenta que se
--     registre con ese email queda vinculada sola.
-- =====================================================================

-- ---------- Plazos ----------------------------------------------------
-- residente_id = '*' es el plazo general del mes; una fila con el id de
-- un residente es una prórroga solo para él.
create table if not exists public.plazos (
  anio          int  not null,
  mes           int  not null check (mes between 1 and 12),
  residente_id  text not null default '*',
  limite        timestamptz not null,
  primary key (anio, mes, residente_id)
);

alter table public.plazos enable row level security;
grant select on public.plazos to anon, authenticated;
grant insert, update, delete on public.plazos to authenticated;

drop policy if exists "leer" on public.plazos;
create policy "leer" on public.plazos for select using (true);
drop policy if exists "admin escribe" on public.plazos;
create policy "admin escribe" on public.plazos for all
  using (public.is_admin()) with check (public.is_admin());

-- ¿Puede todavía el residente tocar sus solicitudes de ese día?
-- Vale la prórroga personal si existe; si no, el plazo general; sin plazo, abierto.
create or replace function public.plazo_abierto(d date, rid text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(
    now() <= coalesce(
      (select limite from plazos p where p.anio = extract(year from d)::int
         and p.mes = extract(month from d)::int and p.residente_id = rid),
      (select limite from plazos p where p.anio = extract(year from d)::int
         and p.mes = extract(month from d)::int and p.residente_id = '*')
    ),
    true);
$$;

-- Solicitudes: el admin siempre (salvo mes cerrado); el residente solo las
-- suyas, con el mes abierto y dentro de plazo.
drop policy if exists "propias" on public.solicitudes;
create policy "propias" on public.solicitudes for all
  using (not public.mes_cerrado(fecha) and (public.is_admin() or
         (residente_id = public.mi_residente() and public.plazo_abierto(fecha, residente_id))))
  with check (not public.mes_cerrado(fecha) and (public.is_admin() or
         (residente_id = public.mi_residente() and public.plazo_abierto(fecha, residente_id))));

-- ---------- Vínculo automático por email -----------------------------
-- Los emails van en una tabla aparte que solo ve el admin (la lista de
-- residentes es pública y no debe mostrar emails).
create table if not exists public.invitaciones (
  residente_id text primary key references public.residentes(id) on delete cascade,
  email        text not null
);
alter table public.invitaciones enable row level security;
revoke all on public.invitaciones from anon;
grant select, insert, update, delete on public.invitaciones to authenticated;
drop policy if exists "solo admin" on public.invitaciones;
create policy "solo admin" on public.invitaciones for all
  using (public.is_admin()) with check (public.is_admin());

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare rid text;
begin
  select i.residente_id into rid from invitaciones i
   where lower(i.email) = lower(new.email)
     and not exists (select 1 from profiles p where p.residente_id = i.residente_id)
   limit 1;
  insert into profiles (id, nombre, email, role, residente_id)
  values (
    new.id,
    new.raw_user_meta_data->>'nombre',
    new.email,
    case when exists (select 1 from profiles where role = 'admin') then 'residente' else 'admin' end,
    rid
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

-- Cuando el admin apunta el email de un residente que ya tenía cuenta sin
-- vincular, se vincula en ese momento.
create or replace function public.vincular_por_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update profiles set residente_id = new.residente_id
   where residente_id is null and lower(email) = lower(new.email)
     and not exists (select 1 from profiles p where p.residente_id = new.residente_id);
  return new;
end;
$$;

drop trigger if exists residente_vincular on public.residentes;
drop trigger if exists invitacion_vincular on public.invitaciones;
create trigger invitacion_vincular after insert or update on public.invitaciones
  for each row execute function public.vincular_por_email();

-- ---------- Que nadie se quede sin admin ------------------------------
create or replace function public.no_quedarse_sin_admin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.role = 'admin' and (tg_op = 'DELETE' or new.role <> 'admin')
     and not exists (select 1 from profiles where role = 'admin' and id <> old.id) then
    raise exception 'Tiene que quedar al menos un administrador.';
  end if;
  return coalesce(new, old);
end;
$$;

drop trigger if exists profiles_un_admin on public.profiles;
create trigger profiles_un_admin before update or delete on public.profiles
  for each row execute function public.no_quedarse_sin_admin();

-- ---------- Comprobación para el vigilante diario ---------------------
-- Devuelve la hora del servidor: el robot de GitHub la llama cada día
-- para que el proyecto no se pause por inactividad.
create or replace function public.ping() returns timestamptz
language sql stable as $$ select now(); $$;
grant execute on function public.ping() to anon, authenticated;
