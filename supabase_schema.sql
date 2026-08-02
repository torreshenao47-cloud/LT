-- ============================================================
-- Lima Transportes S.A.S. · Sistema de Turnos y Novedades
-- Esquema de Supabase (tablas + seguridad + funciones)
--
-- Cómo usar: pegue TODO este archivo en el Editor SQL de su
-- proyecto de Supabase (panel izquierdo → SQL Editor → New query)
-- y presione "Run". Se puede ejecutar una sola vez.
-- ============================================================

-- ---------- 1. TABLAS ----------

create table if not exists colaboradores (
  id text primary key,
  doc text,
  nom text not null,
  car text,
  are text,
  ing date,
  created_at timestamptz default now()
);

create table if not exists turnos (
  codigo text primary key,
  nombre text not null,
  ini text,
  fin text,
  des_ini text,
  des_min int default 0,
  color text,
  tipo text not null default 'T',
  orden int not null default 0
);

create table if not exists programacion (
  col_id text not null references colaboradores(id) on delete cascade,
  fecha date not null,
  turno_codigo text not null,
  ini text,
  fin text,
  des_ini text,
  des_min int,
  primary key (col_id, fecha)
);

create table if not exists parametros (
  id boolean primary key default true check (id),
  semanal numeric default 42,
  noc_ini text default '19:00',
  noc_fin text default '06:00',
  rn numeric default 35,
  hed numeric default 25,
  hen numeric default 75,
  dom numeric default 90,
  max_dia numeric default 2,
  max_sem numeric default 12,
  imput text default 'fin',
  logo text
);
insert into parametros (id) values (true) on conflict (id) do nothing;

-- ---------- 2. SEGURIDAD (RLS) ----------
-- Sin política para "anon": nadie puede leer/escribir estas tablas
-- directamente sin haber iniciado sesión como administrador. El
-- acceso de colaboradores pasa únicamente por las funciones de la
-- sección 3, que exponen solo lo estrictamente necesario.

alter table colaboradores enable row level security;
alter table turnos enable row level security;
alter table programacion enable row level security;
alter table parametros enable row level security;

create policy "admin_full_colaboradores" on colaboradores
  for all to authenticated using (true) with check (true);
create policy "admin_full_turnos" on turnos
  for all to authenticated using (true) with check (true);
create policy "admin_full_programacion" on programacion
  for all to authenticated using (true) with check (true);
create policy "admin_full_parametros" on parametros
  for all to authenticated using (true) with check (true);

-- ---------- 3. FUNCIONES PARA EL LOGIN DE COLABORADOR (rol anon) ----------

-- Lista mínima para el selector del login: sin cédula ni otros datos sensibles.
create or replace function login_listar_colaboradores()
returns table(id text, nom text, are text)
language sql security definer set search_path = public as $$
  select id, nom, are from colaboradores order by nom;
$$;
grant execute on function login_listar_colaboradores() to anon;

-- Verifica la cédula del lado del servidor; solo si coincide devuelve
-- los datos propios y el turno de ese colaborador en el mes pedido.
create or replace function mi_turno(p_col_id text, p_doc text, p_anio int, p_mes int)
returns table(nom text, car text, are text, fecha date, turno_codigo text,
              ini text, fin text, des_ini text, des_min int)
language plpgsql security definer set search_path = public as $$
declare v_doc text;
begin
  select doc into v_doc from colaboradores where id = p_col_id;
  if v_doc is null or trim(v_doc) = '' then
    raise exception 'Colaborador no encontrado o sin documento registrado';
  end if;
  if regexp_replace(v_doc, '\D', '', 'g') <> regexp_replace(coalesce(p_doc,''), '\D', '', 'g') then
    raise exception 'El documento no coincide';
  end if;
  return query
    select c.nom, c.car, c.are, p.fecha, p.turno_codigo, p.ini, p.fin, p.des_ini, p.des_min
    from colaboradores c
    left join programacion p
      on p.col_id = c.id
     and p.fecha >= make_date(p_anio, p_mes, 1)
     and p.fecha <  (make_date(p_anio, p_mes, 1) + interval '1 month')
    where c.id = p_col_id;
end;
$$;
grant execute on function mi_turno(text, text, int, int) to anon;

-- Catálogo de turnos y parámetros (jornada semanal, etc.): necesarios
-- para pintar colores/nombres y el total de horas en la vista del
-- colaborador, sin exponer datos de personal.
create or replace function turnos_publico()
returns setof turnos
language sql security definer set search_path = public as $$
  select * from turnos order by orden;
$$;
grant execute on function turnos_publico() to anon;

create or replace function parametros_publico()
returns setof parametros
language sql security definer set search_path = public as $$
  select * from parametros limit 1;
$$;
grant execute on function parametros_publico() to anon;

-- ---------- 4. RENOMBRAR CÓDIGO DE TURNO (solo administrador) ----------
-- Actualiza atómicamente el catálogo y todas las filas de programación
-- que usaban el código viejo.

create or replace function renombrar_turno(p_viejo text, p_nuevo text)
returns void
language plpgsql security definer set search_path = public as $$
begin
  update turnos set codigo = p_nuevo where codigo = p_viejo;
  update programacion set turno_codigo = p_nuevo where turno_codigo = p_viejo;
end;
$$;
grant execute on function renombrar_turno(text, text) to authenticated;

-- ---------- 5. TIEMPO REAL (solo para administradores autenticados) ----------

alter publication supabase_realtime add table colaboradores, turnos, programacion, parametros;

-- ---------- 6. LOGIN DE ADMINISTRADOR CON USUARIO (además de correo) ----------
-- El usuario se guarda en los "User Metadata" de cada cuenta, en Supabase:
-- Authentication → Users → (clic en la cuenta) → Raw User Meta Data, por ejemplo:
--   {"username": "josmar"}
-- Esta función traduce ese usuario a su correo para poder iniciar sesión.

create or replace function email_por_usuario(p_usuario text)
returns text
language sql security definer set search_path = public, auth as $$
  select email from auth.users where raw_user_meta_data->>'username' = p_usuario limit 1;
$$;
grant execute on function email_por_usuario(text) to anon;
