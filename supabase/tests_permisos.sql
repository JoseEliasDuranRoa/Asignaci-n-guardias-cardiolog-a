-- =====================================================================
-- PRUEBAS DE PERMISOS · Pegar entero en Supabase → SQL Editor → Run.
-- Simula un admin y dos residentes ficticios, comprueba qué puede hacer
-- cada uno y al final DESHACE TODO: el resultado aparece como un "error"
-- con la lista de pruebas (OK / FALLO). No deja nada en la base de datos.
-- =====================================================================
do $$
declare
  u_adm uuid := gen_random_uuid();
  u_a   uuid := gen_random_uuid();
  u_b   uuid := gen_random_uuid();
  res   text := '';
  n     int;
  ok    boolean;
  fallos int := 0;
begin
  -- ---------- Preparación (como dueño de la base) ----------
  insert into residentes (id, nombre, anio, extra) values
    ('zz_test_a', 'ZZ Prueba A', 1, '{}'),
    ('zz_test_b', 'ZZ Prueba B', 2, '{}');
  insert into invitaciones values ('zz_test_a', 'ZZ_A@prueba.invalid');
  insert into auth.users (id, email, raw_user_meta_data) values
    (u_adm, 'zz_adm@prueba.invalid', '{"nombre":"ZZ Admin"}'),
    (u_a,   'zz_a@prueba.invalid',   '{"nombre":"ZZ A"}'),
    (u_b,   'zz_b@prueba.invalid',   '{"nombre":"ZZ B"}');
  update profiles set role = 'admin' where id = u_adm;

  -- 1. Vínculo automático al registrarse con el email apuntado
  select count(*) into n from profiles where id = u_a and residente_id = 'zz_test_a';
  res := res || format(E'\n%s 01 La cuenta de A se vincula sola con su residente', case when n = 1 then 'OK   ' else 'FALLO' end);
  if n <> 1 then fallos := fallos + 1; end if;

  -- 2. Vínculo al apuntar el email después
  insert into invitaciones values ('zz_test_b', 'zz_b@prueba.invalid');
  select count(*) into n from profiles where id = u_b and residente_id = 'zz_test_b';
  res := res || format(E'\n%s 02 La cuenta de B se vincula al apuntar su email', case when n = 1 then 'OK   ' else 'FALLO' end);
  if n <> 1 then fallos := fallos + 1; end if;

  -- Plazos: enero 2099 vencido para todos salvo prórroga de B; febrero sin plazo; marzo cerrado
  insert into plazos values (2099, 1, '*', now() - interval '1 day'), (2099, 1, 'zz_test_b', now() + interval '1 day');
  insert into meses (anio, mes, cerrado) values (2099, 3, true);
  insert into solicitudes values ('2099-02-20', 'zz_test_b', 'sin_guardia');

  -- ---------- Como residente A ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  begin insert into solicitudes values ('2099-02-10', 'zz_test_a', 'sin_guardia'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 03 A pone un bloqueo suyo dentro de plazo', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into solicitudes values ('2099-01-10', 'zz_test_a', 'sin_guardia'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 04 A NO puede poner bloqueos con el plazo vencido', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into solicitudes values ('2099-02-11', 'zz_test_b', 'sin_guardia'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 05 A NO puede poner bloqueos a B', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  delete from solicitudes where residente_id = 'zz_test_b';
  get diagnostics n = row_count;
  res := res || format(E'\n%s 06 A NO puede borrar los bloqueos de B', case when n = 0 then 'OK   ' else 'FALLO' end);
  if n <> 0 then fallos := fallos + 1; end if;

  begin insert into asignaciones values ('2099-02-10', 'guardia', 'zz_test_a'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 07 A NO puede asignarse guardias', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  update profiles set role = 'admin' where id = u_a;
  get diagnostics n = row_count;
  res := res || format(E'\n%s 08 A NO puede hacerse administrador', case when n = 0 then 'OK   ' else 'FALLO' end);
  if n <> 0 then fallos := fallos + 1; end if;

  update residentes set nombre = 'hackeado' where id in ('zz_test_a', 'zz_test_b');
  get diagnostics n = row_count;
  res := res || format(E'\n%s 09 A NO puede cambiar la lista de residentes', case when n = 0 then 'OK   ' else 'FALLO' end);
  if n <> 0 then fallos := fallos + 1; end if;

  begin insert into plazos values (2099, 1, 'zz_test_a', now() + interval '9 day'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 10 A NO puede darse más plazo', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  select count(*) into n from invitaciones;
  res := res || format(E'\n%s 22 A NO puede ver los emails de los residentes', case when n = 0 then 'OK   ' else 'FALLO' end);
  if n <> 0 then fallos := fallos + 1; end if;

  begin insert into ausencias values ('zz_aus_a', 'zz_test_a', 'baja', null, '2099-02-01', '2099-02-03'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 11 A registra una baja suya', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into ausencias values ('zz_aus_b', 'zz_test_b', 'baja', null, '2099-02-01', '2099-02-03'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 12 A NO puede registrar bajas de B', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  -- ---------- Como residente B (tiene prórroga en enero) ----------
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_b, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  begin insert into solicitudes values ('2099-01-10', 'zz_test_b', 'libre'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 13 B sí puede, porque el admin le amplió el plazo', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  -- ---------- Como administrador ----------
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  begin insert into solicitudes values ('2099-01-12', 'zz_test_a', 'libre'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 14 El admin edita bloqueos de cualquiera, aun fuera de plazo', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into plazos values (2099, 2, '*', now() + interval '5 day'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 15 El admin fija plazos', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into asignaciones values ('2099-02-10', 'guardia', 'zz_test_a'); ok := true;
  exception when others then ok := false; end;
  res := res || format(E'\n%s 16 El admin asigna guardias', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  update profiles set role = 'admin' where id = u_b;
  get diagnostics n = row_count;
  res := res || format(E'\n%s 17 El admin hace administrador a otro', case when n = 1 then 'OK   ' else 'FALLO' end);
  if n <> 1 then fallos := fallos + 1; end if;

  begin insert into solicitudes values ('2099-03-05', 'zz_test_a', 'libre'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 18 Nadie toca un mes cerrado', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  -- ---------- Sin iniciar sesión ----------
  execute 'reset role';
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';

  select count(*) into n from residentes where id like 'zz_test_%';
  res := res || format(E'\n%s 19 Sin sesión se puede ver el calendario', case when n = 2 then 'OK   ' else 'FALLO' end);
  if n <> 2 then fallos := fallos + 1; end if;

  begin select count(*) into n from invitaciones; ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 23 Sin sesión NO se ven los emails', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  begin insert into solicitudes values ('2099-02-15', 'zz_test_a', 'libre'); ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 20 Sin sesión NO se puede escribir nada', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  -- ---------- Que nunca se quede sin admin ----------
  execute 'reset role';
  begin update profiles set role = 'residente' where role = 'admin'; ok := false;
  exception when others then ok := true; end;
  res := res || format(E'\n%s 21 No se puede quitar el rol al último administrador', case when ok then 'OK   ' else 'FALLO' end);
  if not ok then fallos := fallos + 1; end if;

  raise exception E'RESULTADO: % de 23 pruebas superadas (todo deshecho, no queda nada guardado)%',
    23 - fallos, res;
end $$;
