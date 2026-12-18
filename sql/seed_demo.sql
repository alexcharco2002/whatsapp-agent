-- ============================================================================
-- Datos demo iniciales — Consultorio 1 y Consultorio 2
-- Script idempotente (puede ejecutarse varias veces sin duplicar registros)
-- ============================================================================

-- 1. Sedes (alineadas con la Propuesta PDF)
INSERT INTO sedes (
  codigo, nombre, direccion, referencia, ciudad, telefono,
  google_maps_url, google_calendar_id, zona_horaria, activa
) VALUES
(
  'consultorio_1',
  'Consultorio 1 - Sede Centro',
  'Av. Principal 450, Piso 2, Oficina 204',
  'Frente al Parque Central, a 2 cuadras de la estación Centro',
  'Ciudad Demo',
  '+59399000101',
  'https://maps.google.com/?q=Consultorio+1+Sede+Centro',
  'REEMPLAZAR_CALENDAR_ID_CONSULTORIO_1',
  'America/Guayaquil',
  TRUE
),
(
  'consultorio_2',
  'Consultorio 2 - Sede Norte',
  'Av. Los Pinos 1280, Local 102',
  'A una cuadra del Centro Comercial Norte',
  'Ciudad Demo',
  '+59399000102',
  'https://maps.google.com/?q=Consultorio+2+Sede+Norte',
  'REEMPLAZAR_CALENDAR_ID_CONSULTORIO_2',
  'America/Guayaquil',
  TRUE
)
ON CONFLICT (codigo) DO NOTHING;

-- 2. Doctor principal encargado
INSERT INTO doctores (
  codigo, nombre_completo, especialidad, telefono_emergencias, email, activo
) VALUES (
  'dr_principal',
  'Dr. Carlos Mendoza',
  'Odontología General y Rehabilitación',
  '+59399000111',
  'dr.mendoza@clinicademo.example',
  TRUE
)
ON CONFLICT (codigo) DO NOTHING;

-- 3. Horarios de atención por sede (rotación realista: Jue tarde en Sede 1, Vie tarde en Sede 2)
-- Consultorio 1: Lunes (1), Miércoles (3) y Jueves (4) -> 09:00-13:00 y 15:00-19:00
INSERT INTO horarios_atencion (sede_id, doctor_id, dia_semana, hora_inicio, hora_fin, duracion_bloque_min)
SELECT s.id, d.id, h.dia_semana, h.hora_inicio, h.hora_fin, 30
FROM sedes s
CROSS JOIN doctores d
CROSS JOIN (
  VALUES
    (1, TIME '09:00', TIME '13:00'),
    (1, TIME '15:00', TIME '19:00'),
    (3, TIME '09:00', TIME '13:00'),
    (3, TIME '15:00', TIME '19:00'),
    (4, TIME '09:00', TIME '13:00'),
    (4, TIME '15:00', TIME '19:00')
) AS h(dia_semana, hora_inicio, hora_fin)
WHERE s.codigo = 'consultorio_1'
  AND d.codigo = 'dr_principal'
ON CONFLICT (sede_id, doctor_id, dia_semana, hora_inicio) DO NOTHING;

-- Consultorio 2: Martes (2) y Viernes (5) -> 09:00-13:00 y 15:00-19:00; Sábado (6) -> 09:00-13:00
INSERT INTO horarios_atencion (sede_id, doctor_id, dia_semana, hora_inicio, hora_fin, duracion_bloque_min)
SELECT s.id, d.id, h.dia_semana, h.hora_inicio, h.hora_fin, 30
FROM sedes s
CROSS JOIN doctores d
CROSS JOIN (
  VALUES
    (2, TIME '09:00', TIME '13:00'),
    (2, TIME '15:00', TIME '19:00'),
    (5, TIME '09:00', TIME '13:00'),
    (5, TIME '15:00', TIME '19:00'),
    (6, TIME '09:00', TIME '13:00')
) AS h(dia_semana, hora_inicio, hora_fin)
WHERE s.codigo = 'consultorio_2'
  AND d.codigo = 'dr_principal'
ON CONFLICT (sede_id, doctor_id, dia_semana, hora_inicio) DO NOTHING;

-- 4. Catálogo de 7 servicios dentales demo en USD
INSERT INTO servicios (
  codigo, nombre, categoria, descripcion, duracion_min,
  precio_desde, precio_hasta, moneda, requiere_evaluacion_previa, condiciones
) VALUES
(
  'evaluacion',
  'Evaluación Dental Completa',
  'Diagnóstico',
  'Revisión clínica integral, diagnóstico inicial y plan de tratamiento personalizado.',
  30, 20.00, 30.00, 'USD', FALSE,
  'Incluye orientación y presupuesto referencial en consulta.'
),
(
  'limpieza',
  'Limpieza Dental con Ultrasonido',
  'Prevención',
  'Profilaxis dental con ultrasonido, remoción de sarro y pulido dental.',
  45, 35.00, 50.00, 'USD', FALSE,
  'Recomendada cada 6 meses. Si hay inflamación severa se realiza evaluación previa.'
),
(
  'blanqueamiento',
  'Blanqueamiento Dental LED',
  'Estética',
  'Aclaramiento dental profesional en consultorio con lámpara LED de baja sensibilidad.',
  60, 120.00, 160.00, 'USD', TRUE,
  'Requiere evaluación previa y estar libre de caries activas o sarro acumulado.'
),
(
  'resina',
  'Curación / Restauración con Resina',
  'Odontología General',
  'Restauración estética con resina fotocurable del color natural del diente.',
  45, 40.00, 65.00, 'USD', FALSE,
  'El precio varía según el tamaño y número de superficies comprometidas.'
),
(
  'ortodoncia',
  'Evaluación de Ortodoncia',
  'Ortodoncia',
  'Valoración de alineación dental, mordida y alternativas de brackets o alineadores.',
  45, 25.00, 35.00, 'USD', FALSE,
  'Si el paciente cuenta con radiografías recientes puede traerlas a la cita.'
),
(
  'endodoncia',
  'Tratamiento de Endodoncia',
  'Endodoncia',
  'Tratamiento de conducto para eliminar dolor o infección y conservar la pieza dental.',
  60, 150.00, 250.00, 'USD', TRUE,
  'Requiere evaluación clínica y radiográfica previa; el costo varía según número de conductos.'
),
(
  'urgencia',
  'Atención de Urgencia Dental',
  'Urgencias',
  'Atención prioritaria para dolor agudo, inflamación, fractura dental o absceso.',
  30, 35.00, 60.00, 'USD', FALSE,
  'Casos con fiebre, hinchazón facial severa o sangrado abundante se derivan de inmediato al doctor.'
)
ON CONFLICT (codigo) DO NOTHING;

-- 5. Disponibilidad de servicios por sede
-- Consultorio 1: todos los servicios disponibles
INSERT INTO sede_servicios (sede_id, servicio_id, disponible, notas_sede)
SELECT s.id, sv.id, TRUE,
  CASE
    WHEN sv.codigo = 'blanqueamiento' THEN 'Sede equipada con lámpara LED clínica.'
    ELSE NULL
  END
FROM sedes s
CROSS JOIN servicios sv
WHERE s.codigo = 'consultorio_1'
ON CONFLICT (sede_id, servicio_id) DO NOTHING;

-- Consultorio 2: todos disponibles excepto blanqueamiento LED (solo en Consultorio 1)
INSERT INTO sede_servicios (sede_id, servicio_id, disponible, notas_sede)
SELECT s.id, sv.id,
  CASE WHEN sv.codigo = 'blanqueamiento' THEN FALSE ELSE TRUE END,
  CASE
    WHEN sv.codigo = 'blanqueamiento'
      THEN 'El blanqueamiento LED se realiza únicamente en Consultorio 1 - Sede Centro.'
    ELSE NULL
  END
FROM sedes s
CROSS JOIN servicios sv
WHERE s.codigo = 'consultorio_2'
ON CONFLICT (sede_id, servicio_id) DO NOTHING;

-- 6. Paciente demo
INSERT INTO pacientes (
  telefono_whatsapp, nombre_completo, telefono_contacto, sede_preferida_id, estado_bot, notas
)
SELECT
  '+59399111222',
  'María López',
  '+59399111222',
  s.id,
  'activo',
  'Paciente demo para pruebas de agendamiento y reprogramación.'
FROM sedes s
WHERE s.codigo = 'consultorio_1'
ON CONFLICT (telefono_whatsapp) DO NOTHING;

-- 7. Cita demo futura (protegida contra duplicados)
INSERT INTO citas (
  paciente_id, sede_id, doctor_id, servicio_id,
  fecha_inicio, fecha_fin, estado, motivo_consulta, origen
)
SELECT
  p.id,
  s.id,
  d.id,
  sv.id,
  (date_trunc('day', NOW() AT TIME ZONE 'America/Guayaquil') + INTERVAL '2 days' + INTERVAL '16 hours') AT TIME ZONE 'America/Guayaquil',
  (date_trunc('day', NOW() AT TIME ZONE 'America/Guayaquil') + INTERVAL '2 days' + INTERVAL '16 hours 30 minutes') AT TIME ZONE 'America/Guayaquil',
  'confirmada',
  'Evaluación dental demo inicial',
  'chat_prototipo'
FROM pacientes p
JOIN sedes s ON s.codigo = 'consultorio_1'
JOIN doctores d ON d.codigo = 'dr_principal'
JOIN servicios sv ON sv.codigo = 'evaluacion'
WHERE p.telefono_whatsapp = '+59399111222'
  AND NOT EXISTS (
    SELECT 1 FROM citas c WHERE c.motivo_consulta = 'Evaluación dental demo inicial'
  );
