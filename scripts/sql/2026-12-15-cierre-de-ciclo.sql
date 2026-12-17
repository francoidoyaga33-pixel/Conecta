-- Cierre de ciclo: registrar si cada alumno finalizó o no su curso, y a qué curso pasa.
-- Correr manualmente en el SQL Editor de Supabase. Es idempotente: se puede correr dos veces.
--
-- 1. En cada matrícula (alumno + curso + año) se guarda el resultado del año:
--    'finalizo' / 'no_finalizo' + motivo (obligatorio si no finalizó) + quién y cuándo lo cargó.
-- 2. Cada curso apunta a su "siguiente nivel" (la escalera). Si no tiene, al inscribir
--    el año siguiente se elige el curso a mano.
-- 3. Los alumnos que ya fueron dados de baja desde el seguimiento de faltas quedan
--    como "No finalizó" con el motivo de la baja.

begin;

-- ── 1. Resultado en la matrícula ──
alter table conecta_matriculas
  add column if not exists resultado text check (resultado in ('finalizo', 'no_finalizo')),
  add column if not exists resultado_motivo text,
  add column if not exists resultado_por uuid references conecta_profiles(id) on delete set null,
  add column if not exists resultado_at timestamptz;

alter table conecta_matriculas drop constraint if exists conecta_matriculas_resultado_motivo;
alter table conecta_matriculas add constraint conecta_matriculas_resultado_motivo
  check (resultado is distinct from 'no_finalizo' or coalesce(trim(resultado_motivo), '') <> '');

-- ── 2. Escalera de niveles ──
alter table conecta_grupos
  add column if not exists siguiente_grupo_id uuid references conecta_grupos(id) on delete set null;

with escalera (nombre, materia, sig_nombre, sig_materia) as (
  values
  -- Robótica
  ('Nivel 1 Conectadito',  'Robótica', 'Nivel 2 Conectadito', 'Robótica'),
  ('Nivel 2 Conectadito',  'Robótica', 'Nivel 1 Conectados',  'Robótica'),
  ('Nivel 1 Conectados',   'Robótica', 'Nivel 2 Conectados',  'Robótica'),
  -- Programación
  ('Nivel 1 Conectaditos', 'Programación', 'Nivel 2 Conectaditos', 'Programación'),
  ('Nivel 2 Conectaditos', 'Programación', 'Nivel 1 Conectados',   'Programación'),
  ('Nivel 1 Conectados',   'Programación', 'Nivel 2 Conectados',   'Programación'),
  ('Programación Nivel I', 'Programación', 'Programación Nivel II', 'Programación'),
  -- Fábrica Digital
  ('Nivel 1 Conectaditos', 'Fábrica Digital', 'Nivel 2 Conectaditos', 'Fábrica Digital'),
  ('Nivel 2 Conectaditos', 'Fábrica Digital', 'Nivel 1 Conectados',   'Fábrica Digital'),
  ('Nivel 1 Conectados',   'Fábrica Digital', 'Nivel 2 Conectados',   'Fábrica Digital'),
  -- Inglés primario: Kids → Starters → Movers A → Movers B → Flyers (→ Teens, pasa a secundario)
  ('Kids',      'Inglés', 'Starters',  'Inglés'),
  ('Starters',  'Inglés', 'Mover "A"', 'Inglés'),
  ('Mover "A"', 'Inglés', 'Mover "B"', 'Inglés'),
  ('Mover "B"', 'Inglés', 'Flyers',    'Inglés'),
  ('Flyers',    'Inglés', 'Teens',     'Inglés'),
  -- Inglés secundario: Teens → 1st year → ... → 6th year
  -- Teens → 1st Year queda sin definir: hay dos divisiones, (1) y (2); se elige al inscribir.
  -- 5th Year → 6th Year queda sin definir: todavía no existe el curso 6th Year.
  ('1st Year (1)', 'Inglés', '2nd Year (1)', 'Inglés'),
  ('1st Year (2)', 'Inglés', '2nd Year (2)', 'Inglés'),
  ('2nd Year (1)', 'Inglés', '3rd Year',     'Inglés'),
  ('2nd Year (2)', 'Inglés', '3rd Year',     'Inglés'),
  ('3rd Year',     'Inglés', '4th Year',     'Inglés'),
  ('4th Year',     'Inglés', '5th Year',     'Inglés'),
  -- Inglés adultos: 1st level → 2nd level → 3rd level → Advanced I → Advanced II
  ('1st Level',  'Inglés', '2nd Level',   'Inglés'),
  ('2nd Level',  'Inglés', '3rd Level',   'Inglés'),
  ('3rd Level',  'Inglés', 'Advanced I',  'Inglés'),
  ('Advanced I', 'Inglés', 'Advanced II', 'Inglés')
  -- A CONFIRMAR antes de agregar (Finanzas):
  -- ,('Nivel 1 Kids', 'Finanzas', 'Nivel 1 Jóvenes Emprendedores', 'Finanzas')
)
update conecta_grupos g
set siguiente_grupo_id = s.id
from escalera e
join conecta_grupos s on s.nombre = e.sig_nombre and s.materia = e.sig_materia
where g.nombre = e.nombre and g.materia = e.materia;

-- OPCIONAL: corregir la etiqueta de etapa de los cursos de inglés. Hoy Teens y los
-- cursos de adultos figuran como "Primaria" (se ve en los desplegables: "1st Level · Inglés · Primaria").
-- update conecta_grupos set nivel = 'Secundaria' where materia = 'Inglés' and nombre = 'Teens';
-- update conecta_grupos set nivel = 'Adultos' where materia = 'Inglés'
--   and nombre in ('1st Level', '2nd Level', '3rd Level', 'Advanced I', 'Advanced II');

-- ── 3. Bajas ya registradas → "No finalizó" ──
update conecta_matriculas m
set resultado = 'no_finalizo',
    resultado_motivo = 'Baja: ' || s.motivo_baja,
    resultado_por = s.cerrado_por,
    resultado_at = s.cerrado_at
from conecta_seguimientos s
where s.estado = 'baja'
  and s.alumno_id = m.alumno_id
  and s.grupo_id = m.grupo_id
  and m.resultado is null
  and m.estado = 'inactivo'
  and m.ciclo_lectivo = extract(year from s.cerrado_at)::int;

commit;

-- Verificación: la escalera como quedó (los que dicen "—" no tienen siguiente nivel).
select g.materia, g.nombre as curso, coalesce(s.nombre, '—') as siguiente
from conecta_grupos g
left join conecta_grupos s on s.id = g.siguiente_grupo_id
order by g.materia, g.nombre;
