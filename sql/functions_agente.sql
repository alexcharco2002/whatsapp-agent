-- ============================================================================
-- Funciones determinísticas del Agente IA — PostgreSQL / Supabase
-- Diseñadas para recibir parámetros desde n8n ($fromAI) de forma segura.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Consultar catálogo de sedes, horarios y servicios
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_consultar_catalogo(
  p_busqueda TEXT DEFAULT '',
  p_sede_codigo TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  v_busqueda TEXT := NULLIF(BTRIM(COALESCE(p_busqueda, '')), '');
  v_sede_codigo TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_sede_codigo, ''))), '');
  v_sedes JSONB;
  v_servicios JSONB;
BEGIN
  SELECT COALESCE(jsonb_agg(sede_obj ORDER BY codigo), '[]'::jsonb)
  INTO v_sedes
  FROM (
    SELECT
      s.codigo,
      jsonb_build_object(
        'codigo', s.codigo,
        'nombre', s.nombre,
        'direccion', s.direccion,
        'referencia', s.referencia,
        'telefono', s.telefono,
        'google_maps_url', s.google_maps_url,
        'zona_horaria', s.zona_horaria,
        'horarios', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object(
              'dia_numero', h.dia_semana,
              'dia_nombre', CASE h.dia_semana
                WHEN 1 THEN 'Lunes'
                WHEN 2 THEN 'Martes'
                WHEN 3 THEN 'Miércoles'
                WHEN 4 THEN 'Jueves'
                WHEN 5 THEN 'Viernes'
                WHEN 6 THEN 'Sábado'
                WHEN 7 THEN 'Domingo'
              END,
              'hora_inicio', to_char(h.hora_inicio, 'HH24:MI'),
              'hora_fin', to_char(h.hora_fin, 'HH24:MI'),
              'doctor', d.nombre_completo
            )
            ORDER BY h.dia_semana, h.hora_inicio
          )
          FROM horarios_atencion h
          JOIN doctores d ON d.id = h.doctor_id
          WHERE h.sede_id = s.id
            AND h.activo = TRUE
            AND d.activo = TRUE
        ), '[]'::jsonb)
      ) AS sede_obj
    FROM sedes s
    WHERE s.activa = TRUE
      AND (v_sede_codigo IS NULL OR s.codigo = v_sede_codigo)
  ) t;

  SELECT COALESCE(jsonb_agg(srv_obj ORDER BY nombre), '[]'::jsonb)
  INTO v_servicios
  FROM (
    SELECT
      sv.nombre,
      jsonb_build_object(
        'codigo', sv.codigo,
        'nombre', sv.nombre,
        'categoria', sv.categoria,
        'descripcion', sv.descripcion,
        'duracion_min', sv.duracion_min,
        'precio_desde', sv.precio_desde,
        'precio_hasta', sv.precio_hasta,
        'moneda', sv.moneda,
        'requiere_evaluacion_previa', sv.requiere_evaluacion_previa,
        'condiciones', sv.condiciones,
        'disponibilidad_por_sede', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object(
              'sede_codigo', s.codigo,
              'sede_nombre', s.nombre,
              'disponible', ss.disponible,
              'notas_sede', ss.notas_sede
            )
            ORDER BY s.codigo
          )
          FROM sede_servicios ss
          JOIN sedes s ON s.id = ss.sede_id
          WHERE ss.servicio_id = sv.id
            AND s.activa = TRUE
            AND (v_sede_codigo IS NULL OR s.codigo = v_sede_codigo)
        ), '[]'::jsonb)
      ) AS srv_obj
    FROM servicios sv
    WHERE sv.activo = TRUE
      AND (
        v_busqueda IS NULL
        OR sv.codigo ILIKE '%' || v_busqueda || '%'
        OR sv.nombre ILIKE '%' || v_busqueda || '%'
        OR sv.categoria ILIKE '%' || v_busqueda || '%'
        OR sv.descripcion ILIKE '%' || v_busqueda || '%'
      )
  ) t;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'zona_horaria', 'America/Guayaquil',
    'sedes', v_sedes,
    'servicios', v_servicios
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Consultar disponibilidad real por sede, rango de fechas y franja
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_consultar_disponibilidad(
  p_fecha_desde TEXT DEFAULT '',
  p_fecha_hasta TEXT DEFAULT '',
  p_sede_codigo TEXT DEFAULT '',
  p_franja TEXT DEFAULT 'todas',
  p_duracion_min TEXT DEFAULT '30'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  v_tz CONSTANT TEXT := 'America/Guayaquil';
  v_hoy DATE := (NOW() AT TIME ZONE v_tz)::DATE;
  v_fecha_desde_txt TEXT := NULLIF(BTRIM(COALESCE(p_fecha_desde, '')), '');
  v_fecha_hasta_txt TEXT := NULLIF(BTRIM(COALESCE(p_fecha_hasta, '')), '');
  v_sede_codigo TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_sede_codigo, ''))), '');
  v_franja TEXT := LOWER(BTRIM(COALESCE(NULLIF(BTRIM(COALESCE(p_franja, '')), ''), 'todas')));
  v_duracion INTEGER;
  v_fecha_desde DATE;
  v_fecha_hasta DATE;
  v_total INTEGER := 0;
  v_slots JSONB := '[]'::jsonb;
  v_sedes_calendarios JSONB := '[]'::jsonb;
BEGIN
  v_duracion := CASE
    WHEN BTRIM(COALESCE(p_duracion_min, '')) ~ '^[0-9]+$'
      THEN LEAST(GREATEST(BTRIM(p_duracion_min)::INTEGER, 15), 180)
    ELSE 30
  END;

  IF v_fecha_desde_txt ~ '^\d{4}-\d{2}-\d{2}$' THEN
    BEGIN
      v_fecha_desde := v_fecha_desde_txt::DATE;
    EXCEPTION WHEN OTHERS THEN
      v_fecha_desde := v_hoy;
    END;
  ELSE
    v_fecha_desde := v_hoy;
  END IF;

  IF v_fecha_desde < v_hoy THEN
    v_fecha_desde := v_hoy;
  END IF;

  IF v_fecha_hasta_txt ~ '^\d{4}-\d{2}-\d{2}$' THEN
    BEGIN
      v_fecha_hasta := v_fecha_hasta_txt::DATE;
    EXCEPTION WHEN OTHERS THEN
      v_fecha_hasta := v_fecha_desde + 6;
    END;
  ELSE
    v_fecha_hasta := v_fecha_desde + 6;
  END IF;

  IF v_fecha_hasta < v_fecha_desde THEN
    v_fecha_hasta := v_fecha_desde;
  END IF;

  IF (v_fecha_hasta - v_fecha_desde) > 13 THEN
    v_fecha_hasta := v_fecha_desde + 13;
  END IF;

  IF v_franja NOT IN ('manana', 'mañana', 'tarde', 'todas') THEN
    v_franja := 'todas';
  END IF;

  WITH dias AS (
    SELECT gs::DATE AS fecha
    FROM generate_series(v_fecha_desde, v_fecha_hasta, INTERVAL '1 day') AS gs
  ),
  candidatos AS (
    SELECT
      d_cal.fecha,
      EXTRACT(ISODOW FROM d_cal.fecha)::INTEGER AS dia_iso,
      s.id AS sede_id,
      s.codigo AS sede_codigo,
      s.nombre AS sede_nombre,
      doc.id AS doctor_id,
      doc.nombre_completo AS doctor_nombre,
      slot_ts::TIME AS hora_slot,
      ((d_cal.fecha + slot_ts::TIME) AT TIME ZONE v_tz) AS slot_inicio,
      (((d_cal.fecha + slot_ts::TIME) + make_interval(mins => v_duracion)) AT TIME ZONE v_tz) AS slot_fin
    FROM dias d_cal
    JOIN horarios_atencion h
      ON h.dia_semana = EXTRACT(ISODOW FROM d_cal.fecha)::INTEGER
     AND h.activo = TRUE
    JOIN sedes s
      ON s.id = h.sede_id
     AND s.activa = TRUE
     AND (v_sede_codigo IS NULL OR s.codigo = v_sede_codigo)
    JOIN doctores doc
      ON doc.id = h.doctor_id
     AND doc.activo = TRUE
    CROSS JOIN LATERAL generate_series(
      d_cal.fecha + h.hora_inicio,
      d_cal.fecha + h.hora_fin - make_interval(mins => v_duracion),
      make_interval(mins => h.duracion_bloque_min)
    ) AS slot_ts
    WHERE (
      v_franja = 'todas'
      OR (v_franja IN ('manana', 'mañana') AND slot_ts::TIME < TIME '13:00')
      OR (v_franja = 'tarde' AND slot_ts::TIME >= TIME '14:00')
    )
  ),
  libres AS (
    SELECT *
    FROM candidatos cand
    WHERE cand.slot_inicio > (NOW() + INTERVAL '30 minutes')
      AND NOT EXISTS (
        SELECT 1
        FROM citas c
        WHERE c.estado IN ('pendiente', 'confirmada', 'reprogramada')
          AND (c.doctor_id = cand.doctor_id OR c.sede_id = cand.sede_id)
          AND c.fecha_inicio < cand.slot_fin
          AND c.fecha_fin > cand.slot_inicio
      )
    ORDER BY cand.slot_inicio, cand.sede_codigo
  )
  SELECT
    (SELECT COUNT(*) FROM libres),
    COALESCE((
      SELECT jsonb_agg(slot_obj)
      FROM (
        SELECT jsonb_build_object(
          'dia_semana', CASE l.dia_iso
            WHEN 1 THEN 'Lunes'
            WHEN 2 THEN 'Martes'
            WHEN 3 THEN 'Miércoles'
            WHEN 4 THEN 'Jueves'
            WHEN 5 THEN 'Viernes'
            WHEN 6 THEN 'Sábado'
            WHEN 7 THEN 'Domingo'
          END,
          'fecha', to_char(l.fecha, 'YYYY-MM-DD'),
          'hora_inicio', to_char(l.hora_slot, 'HH24:MI'),
          'hora_fin', to_char((l.slot_fin AT TIME ZONE v_tz)::TIME, 'HH24:MI'),
          'sede_codigo', l.sede_codigo,
          'sede_nombre', l.sede_nombre,
          'doctor_nombre', l.doctor_nombre,
          'inicio_iso', to_char(l.slot_inicio AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
          'fin_iso', to_char(l.slot_fin AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"')
        ) AS slot_obj
        FROM libres l
        LIMIT 120
      ) sub
    ), '[]'::jsonb)
  INTO v_total, v_slots;

  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'sede_codigo', s.codigo,
      'sede_nombre', s.nombre,
      'google_calendar_id', s.google_calendar_id,
      'time_min', to_char(v_fecha_desde, 'YYYY-MM-DD') || 'T00:00:00-05:00',
      'time_max', to_char(v_fecha_hasta, 'YYYY-MM-DD') || 'T23:59:59-05:00'
    )
    ORDER BY s.codigo
  ), '[]'::jsonb)
  INTO v_sedes_calendarios
  FROM sedes s
  WHERE s.activa = TRUE
    AND s.google_calendar_id IS NOT NULL
    AND s.google_calendar_id LIKE '%@%';

  RETURN jsonb_build_object(
    'ok', TRUE,
    'zona_horaria', v_tz,
    'fecha_desde', to_char(v_fecha_desde, 'YYYY-MM-DD'),
    'fecha_hasta', to_char(v_fecha_hasta, 'YYYY-MM-DD'),
    'duracion_min', v_duracion,
    'franja', v_franja,
    'total_slots_encontrados', v_total,
    'sedes_calendarios', v_sedes_calendarios,
    'slots', v_slots
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Gestionar citas: listar, agendar, reprogramar, cancelar
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_gestionar_cita(
  p_accion TEXT,
  p_session_id TEXT,
  p_nombre_paciente TEXT DEFAULT '',
  p_telefono_contacto TEXT DEFAULT '',
  p_sede_codigo TEXT DEFAULT '',
  p_servicio_codigo TEXT DEFAULT '',
  p_fecha_inicio_iso TEXT DEFAULT '',
  p_motivo TEXT DEFAULT '',
  p_cita_id TEXT DEFAULT '',
  p_motivo_cancelacion TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  v_tz CONSTANT TEXT := 'America/Guayaquil';
  v_accion TEXT := LOWER(BTRIM(COALESCE(p_accion, '')));
  v_nombre TEXT := NULLIF(BTRIM(COALESCE(p_nombre_paciente, '')), '');
  v_telefono TEXT := NULLIF(BTRIM(COALESCE(p_telefono_contacto, '')), '');
  v_identificador TEXT := COALESCE(
    NULLIF(BTRIM(COALESCE(p_session_id, '')), ''),
    v_telefono,
    'chat_anonimo'
  );
  v_sede_codigo TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_sede_codigo, ''))), '');
  v_servicio_codigo TEXT := COALESCE(NULLIF(LOWER(BTRIM(COALESCE(p_servicio_codigo, ''))), ''), 'evaluacion');
  v_fecha_txt TEXT := NULLIF(BTRIM(COALESCE(p_fecha_inicio_iso, '')), '');
  v_motivo TEXT := NULLIF(BTRIM(COALESCE(p_motivo, '')), '');
  v_cita_id_txt TEXT := NULLIF(BTRIM(COALESCE(p_cita_id, '')), '');
  v_motivo_cancelacion TEXT := COALESCE(NULLIF(BTRIM(COALESCE(p_motivo_cancelacion, '')), ''), 'Cancelada por el paciente');

  v_sede RECORD;
  v_doctor RECORD;
  v_servicio RECORD;
  v_paciente_id UUID;
  v_cita RECORD;
  v_cita_uuid UUID;
  v_cita_id_actual UUID := NULL;
  v_cita_sede_id UUID := NULL;
  v_cita_servicio_id UUID := NULL;
  v_cita_google_event_id_anterior TEXT := NULL;
  v_sede_anterior_calendar_id TEXT := NULL;
  v_paciente_rec RECORD;
  v_fecha_inicio TIMESTAMPTZ;
  v_fecha_fin TIMESTAMPTZ;
  v_local_inicio TIMESTAMP;
  v_local_fin TIMESTAMP;
  v_dia_iso INTEGER;
  v_disponible_sede BOOLEAN;
  v_nota_sede TEXT;
  v_en_horario BOOLEAN;
  v_citas_list JSONB;
BEGIN
  IF v_accion NOT IN ('listar', 'agendar', 'reprogramar', 'cancelar') THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'Acción inválida. Usa: listar, agendar, reprogramar o cancelar.'
    );
  END IF;

  -- Acción LISTAR
  IF v_accion = 'listar' THEN
    SELECT COALESCE(jsonb_agg(c_obj ORDER BY fecha_inicio), '[]'::jsonb)
    INTO v_citas_list
    FROM (
      SELECT
        c.fecha_inicio,
        jsonb_build_object(
          'cita_id', c.id,
          'sede_codigo', s.codigo,
          'sede_nombre', s.nombre,
          'direccion', s.direccion,
          'google_maps_url', s.google_maps_url,
          'servicio_codigo', COALESCE(sv.codigo, 'evaluacion'),
          'servicio', COALESCE(sv.nombre, 'Evaluación Dental'),
          'doctor', d.nombre_completo,
          'estado', c.estado,
          'fecha_hora_local', to_char(c.fecha_inicio AT TIME ZONE v_tz, 'YYYY-MM-DD HH24:MI'),
          'inicio_iso', to_char(c.fecha_inicio AT TIME ZONE v_tz, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
          'motivo', c.motivo_consulta
        ) AS c_obj
      FROM citas c
      JOIN pacientes p ON p.id = c.paciente_id
      JOIN sedes s ON s.id = c.sede_id
      JOIN doctores d ON d.id = c.doctor_id
      LEFT JOIN servicios sv ON sv.id = c.servicio_id
      WHERE c.estado IN ('pendiente', 'confirmada', 'reprogramada')
        AND c.fecha_inicio >= (NOW() - INTERVAL '2 hours')
        AND (
          p.telefono_whatsapp = v_identificador
          OR (v_telefono IS NOT NULL AND (p.telefono_contacto = v_telefono OR p.telefono_whatsapp = v_telefono))
        )
    ) sub;

    RETURN jsonb_build_object(
      'ok', TRUE,
      'accion', 'listar',
      'total', jsonb_array_length(v_citas_list),
      'citas', v_citas_list
    );
  END IF;

  -- Acción CANCELAR
  IF v_accion = 'cancelar' THEN
    IF v_cita_id_txt ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      v_cita_uuid := v_cita_id_txt::UUID;
      SELECT c.*, s.nombre AS sede_nombre, s.google_calendar_id
      INTO v_cita
      FROM citas c
      JOIN sedes s ON s.id = c.sede_id
      WHERE c.id = v_cita_uuid
        AND c.estado IN ('pendiente', 'confirmada', 'reprogramada');
    ELSE
      SELECT c.*, s.nombre AS sede_nombre, s.google_calendar_id
      INTO v_cita
      FROM citas c
      JOIN pacientes p ON p.id = c.paciente_id
      JOIN sedes s ON s.id = c.sede_id
      WHERE c.estado IN ('pendiente', 'confirmada', 'reprogramada')
        AND c.fecha_inicio >= (NOW() - INTERVAL '2 hours')
        AND (
          p.telefono_whatsapp = v_identificador
          OR (v_telefono IS NOT NULL AND (p.telefono_contacto = v_telefono OR p.telefono_whatsapp = v_telefono))
        )
      ORDER BY c.fecha_inicio ASC
      LIMIT 1;
    END IF;

    IF NOT FOUND THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'error', 'No se encontró ninguna cita activa para cancelar.'
      );
    END IF;

    UPDATE citas
    SET estado = 'cancelada',
        motivo_cancelacion = v_motivo_cancelacion
    WHERE id = v_cita.id;

    RETURN jsonb_build_object(
      'ok', TRUE,
      'accion', 'cancelada',
      'cita_id', v_cita.id,
      'sede_nombre', v_cita.sede_nombre,
      'fecha_hora_local', to_char(v_cita.fecha_inicio AT TIME ZONE v_tz, 'YYYY-MM-DD HH24:MI'),
      'google_calendar_id', v_cita.google_calendar_id,
      'google_event_id_anterior', v_cita.google_event_id,
      'mensaje', 'Cita cancelada y horario liberado.'
    );
  END IF;

  -- Para AGENDAR y REPROGRAMAR: localizar cita si es reprogramación
  IF v_accion = 'reprogramar' THEN
    IF v_cita_id_txt ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      v_cita_uuid := v_cita_id_txt::UUID;
      SELECT c.*
      INTO v_cita
      FROM citas c
      WHERE c.id = v_cita_uuid
        AND c.estado IN ('pendiente', 'confirmada', 'reprogramada');
    ELSE
      SELECT c.*
      INTO v_cita
      FROM citas c
      JOIN pacientes p ON p.id = c.paciente_id
      WHERE c.estado IN ('pendiente', 'confirmada', 'reprogramada')
        AND c.fecha_inicio >= (NOW() - INTERVAL '2 hours')
        AND (
          p.telefono_whatsapp = v_identificador
          OR (v_telefono IS NOT NULL AND (p.telefono_contacto = v_telefono OR p.telefono_whatsapp = v_telefono))
        )
      ORDER BY c.fecha_inicio ASC
      LIMIT 1;
    END IF;

    IF NOT FOUND THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'error', 'No se encontró una cita activa para reprogramar.'
      );
    END IF;

    v_cita_id_actual := v_cita.id;
    v_cita_sede_id := v_cita.sede_id;
    v_cita_servicio_id := v_cita.servicio_id;
    v_cita_google_event_id_anterior := v_cita.google_event_id;
    SELECT google_calendar_id INTO v_sede_anterior_calendar_id FROM sedes WHERE id = v_cita.sede_id;
  END IF;

  -- Validar campos obligatorios de fecha
  IF v_fecha_txt IS NULL THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'Falta fecha_inicio_iso (ej. 2026-12-24T17:00:00-05:00).'
    );
  END IF;

  BEGIN
    IF v_fecha_txt ~ '(Z|[+-][0-9]{2}:?[0-9]{2})$' THEN
      v_fecha_inicio := v_fecha_txt::TIMESTAMPTZ;
    ELSE
      v_fecha_inicio := (v_fecha_txt::TIMESTAMP AT TIME ZONE v_tz);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'Formato de fecha inválido en fecha_inicio_iso. Usa formato ISO como 2026-12-24T17:00:00-05:00.'
    );
  END;

  IF v_fecha_inicio <= NOW() THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'La fecha y hora elegida ya pasó. Elige un horario futuro.'
    );
  END IF;

  -- Resolver sede
  IF v_sede_codigo IS NULL AND v_accion = 'reprogramar' THEN
    SELECT * INTO v_sede FROM sedes WHERE id = v_cita_sede_id AND activa = TRUE;
  ELSE
    IF v_sede_codigo IS NULL THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'error', 'Falta sede_codigo (consultorio_1 o consultorio_2).'
      );
    END IF;
    SELECT * INTO v_sede FROM sedes WHERE codigo = v_sede_codigo AND activa = TRUE;
  END IF;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'No se encontró la sede activa indicada.'
    );
  END IF;

  -- Resolver doctor
  SELECT * INTO v_doctor FROM doctores WHERE codigo = 'dr_principal' AND activo = TRUE LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'error', 'No hay un doctor activo configurado.');
  END IF;

  -- Resolver servicio
  IF v_accion = 'reprogramar' AND NULLIF(LOWER(BTRIM(COALESCE(p_servicio_codigo, ''))), '') IS NULL AND v_cita_servicio_id IS NOT NULL THEN
    SELECT * INTO v_servicio FROM servicios WHERE id = v_cita_servicio_id AND activo = TRUE;
  ELSE
    SELECT * INTO v_servicio FROM servicios WHERE codigo = v_servicio_codigo AND activo = TRUE;
  END IF;

  IF NOT FOUND THEN
    SELECT * INTO v_servicio FROM servicios WHERE codigo = 'evaluacion' AND activo = TRUE;
  END IF;

  -- Verificar disponibilidad del servicio en la sede
  SELECT ss.disponible, ss.notas_sede
  INTO v_disponible_sede, v_nota_sede
  FROM sede_servicios ss
  WHERE ss.sede_id = v_sede.id
    AND ss.servicio_id = v_servicio.id;

  IF COALESCE(v_disponible_sede, TRUE) = FALSE THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', COALESCE(v_nota_sede, 'Este servicio no está disponible en la sede seleccionada.')
    );
  END IF;

  v_fecha_fin := v_fecha_inicio + make_interval(mins => v_servicio.duracion_min);
  v_local_inicio := v_fecha_inicio AT TIME ZONE v_tz;
  v_local_fin := v_fecha_fin AT TIME ZONE v_tz;
  v_dia_iso := EXTRACT(ISODOW FROM v_local_inicio)::INTEGER;

  -- Verificar horario de atención de la sede
  SELECT EXISTS (
    SELECT 1
    FROM horarios_atencion h
    WHERE h.sede_id = v_sede.id
      AND h.doctor_id = v_doctor.id
      AND h.dia_semana = v_dia_iso
      AND h.activo = TRUE
      AND v_local_inicio::DATE = v_local_fin::DATE
      AND v_local_inicio::TIME >= h.hora_inicio
      AND v_local_fin::TIME <= h.hora_fin
  )
  INTO v_en_horario;

  IF NOT v_en_horario THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'El horario solicitado está fuera del horario de atención de ' || v_sede.nombre || '. Consulta la agenda disponible primero.'
    );
  END IF;

  -- Verificar solapamiento de citas
  IF EXISTS (
    SELECT 1
    FROM citas c
    WHERE c.estado IN ('pendiente', 'confirmada', 'reprogramada')
      AND (v_cita_id_actual IS NULL OR c.id <> v_cita_id_actual)
      AND (c.doctor_id = v_doctor.id OR c.sede_id = v_sede.id)
      AND c.fecha_inicio < v_fecha_fin
      AND c.fecha_fin > v_fecha_inicio
  ) THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'error', 'Ese horario ya fue ocupado. Por favor consulta nuevamente los horarios libres.'
    );
  END IF;

  IF v_accion = 'agendar' THEN
    IF v_nombre IS NULL THEN
      RETURN jsonb_build_object(
        'ok', FALSE,
        'error', 'Falta el nombre completo del paciente para confirmar la cita.'
      );
    END IF;

    INSERT INTO pacientes (
      telefono_whatsapp, nombre_completo, telefono_contacto, sede_preferida_id
    ) VALUES (
      v_identificador, v_nombre, COALESCE(v_telefono, v_identificador), v_sede.id
    )
    ON CONFLICT (telefono_whatsapp) DO UPDATE SET
      nombre_completo = COALESCE(EXCLUDED.nombre_completo, pacientes.nombre_completo),
      telefono_contacto = COALESCE(NULLIF(v_telefono, ''), pacientes.telefono_contacto),
      sede_preferida_id = EXCLUDED.sede_preferida_id
    RETURNING id INTO v_paciente_id;

    INSERT INTO citas (
      paciente_id, sede_id, doctor_id, servicio_id,
      fecha_inicio, fecha_fin, estado, motivo_consulta, origen
    ) VALUES (
      v_paciente_id, v_sede.id, v_doctor.id, v_servicio.id,
      v_fecha_inicio, v_fecha_fin, 'confirmada',
      COALESCE(v_motivo, v_servicio.nombre), 'chat_prototipo'
    )
    RETURNING * INTO v_cita;

    RETURN jsonb_build_object(
      'ok', TRUE,
      'accion', 'agendada',
      'cita_id', v_cita.id,
      'paciente', v_nombre,
      'telefono_contacto', COALESCE(v_telefono, v_identificador),
      'sede_codigo', v_sede.codigo,
      'sede_nombre', v_sede.nombre,
      'direccion', v_sede.direccion,
      'referencia', v_sede.referencia,
      'google_maps_url', v_sede.google_maps_url,
      'doctor', v_doctor.nombre_completo,
      'servicio', v_servicio.nombre,
      'duracion_min', v_servicio.duracion_min,
      'motivo', COALESCE(v_motivo, v_servicio.nombre),
      'fecha_hora_local', to_char(v_local_inicio, 'YYYY-MM-DD HH24:MI'),
      'inicio_iso', to_char(v_local_inicio, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
      'fin_iso', to_char(v_local_fin, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
      'google_calendar_id', v_sede.google_calendar_id
    );
  END IF;

  -- Reprogramación
  UPDATE citas
  SET sede_id = v_sede.id,
      servicio_id = v_servicio.id,
      fecha_inicio = v_fecha_inicio,
      fecha_fin = v_fecha_fin,
      estado = 'reprogramada',
      motivo_consulta = COALESCE(v_motivo, motivo_consulta)
  WHERE id = v_cita.id
  RETURNING * INTO v_cita;

  SELECT nombre_completo, telefono_contacto
  INTO v_paciente_rec
  FROM pacientes
  WHERE id = v_cita.paciente_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'accion', 'reprogramada',
    'cita_id', v_cita.id,
    'paciente', COALESCE(v_paciente_rec.nombre_completo, 'Paciente'),
    'telefono_contacto', COALESCE(v_paciente_rec.telefono_contacto, ''),
    'sede_codigo', v_sede.codigo,
    'sede_nombre', v_sede.nombre,
    'direccion', v_sede.direccion,
    'referencia', v_sede.referencia,
    'google_maps_url', v_sede.google_maps_url,
    'doctor', v_doctor.nombre_completo,
    'servicio', v_servicio.nombre,
    'motivo', COALESCE(v_motivo, v_cita.motivo_consulta, v_servicio.nombre),
    'fecha_hora_local', to_char(v_local_inicio, 'YYYY-MM-DD HH24:MI'),
    'inicio_iso', to_char(v_local_inicio, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
    'fin_iso', to_char(v_local_fin, 'YYYY-MM-DD"T"HH24:MI:SS"-05:00"'),
    'google_calendar_id', v_sede.google_calendar_id,
    'google_event_id_anterior', v_cita_google_event_id_anterior,
    'sede_anterior_calendar_id', v_sede_anterior_calendar_id
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Derivar emergencia al doctor y pausar el bot automáticamente
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_derivar_emergencia(
  p_session_id TEXT,
  p_nombre_paciente TEXT DEFAULT '',
  p_telefono_contacto TEXT DEFAULT '',
  p_motivo TEXT DEFAULT '',
  p_resumen_para_doctor TEXT DEFAULT '',
  p_nivel_urgencia TEXT DEFAULT 'alta',
  p_sede_codigo TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  v_nombre TEXT := NULLIF(BTRIM(COALESCE(p_nombre_paciente, '')), '');
  v_telefono TEXT := NULLIF(BTRIM(COALESCE(p_telefono_contacto, '')), '');
  v_identificador TEXT := COALESCE(
    NULLIF(BTRIM(COALESCE(p_session_id, '')), ''),
    v_telefono,
    'chat_anonimo'
  );
  v_motivo TEXT := COALESCE(NULLIF(BTRIM(COALESCE(p_motivo, '')), ''), 'Urgencia dental reportada por chat');
  v_resumen TEXT := COALESCE(NULLIF(BTRIM(COALESCE(p_resumen_para_doctor, '')), ''), v_motivo);
  v_nivel TEXT := LOWER(BTRIM(COALESCE(NULLIF(BTRIM(COALESCE(p_nivel_urgencia, '')), ''), 'alta')));
  v_sede_codigo TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_sede_codigo, ''))), '');

  v_paciente_id UUID;
  v_sede_id UUID;
  v_doctor RECORD;
  v_derivacion_id UUID;
BEGIN
  IF v_nivel NOT IN ('alta', 'media') THEN
    v_nivel := 'alta';
  END IF;

  IF v_sede_codigo IS NOT NULL THEN
    SELECT id INTO v_sede_id FROM sedes WHERE codigo = v_sede_codigo AND activa = TRUE LIMIT 1;
  END IF;

  SELECT * INTO v_doctor FROM doctores WHERE codigo = 'dr_principal' AND activo = TRUE LIMIT 1;

  INSERT INTO pacientes (
    telefono_whatsapp, nombre_completo, telefono_contacto, sede_preferida_id,
    estado_bot, bot_pausado_hasta
  ) VALUES (
    v_identificador, v_nombre, COALESCE(v_telefono, v_identificador), v_sede_id,
    'pausado', NOW() + INTERVAL '4 hours'
  )
  ON CONFLICT (telefono_whatsapp) DO UPDATE SET
    nombre_completo = COALESCE(EXCLUDED.nombre_completo, pacientes.nombre_completo),
    telefono_contacto = COALESCE(NULLIF(v_telefono, ''), pacientes.telefono_contacto),
    sede_preferida_id = COALESCE(EXCLUDED.sede_preferida_id, pacientes.sede_preferida_id),
    estado_bot = 'pausado',
    bot_pausado_hasta = NOW() + INTERVAL '4 hours'
  RETURNING id INTO v_paciente_id;

  INSERT INTO derivaciones_emergencia (
    paciente_id, sede_id, doctor_id, nivel_urgencia, motivo,
    resumen_para_doctor, estado, notificado_a
  ) VALUES (
    v_paciente_id, v_sede_id, v_doctor.id, v_nivel, v_motivo,
    v_resumen, 'pendiente', v_doctor.telefono_emergencias
  )
  RETURNING id INTO v_derivacion_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'derivacion_id', v_derivacion_id,
    'bot_pausado', TRUE,
    'doctor_nombre', v_doctor.nombre_completo,
    'telefono_emergencias', v_doctor.telefono_emergencias,
    'resumen_enviado_al_doctor', v_resumen
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Guardar el google_event_id devuelto por Google Calendar en la tabla citas
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_guardar_google_event_id(
  p_cita_id TEXT,
  p_google_event_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  v_cita_id_txt TEXT := NULLIF(BTRIM(COALESCE(p_cita_id, '')), '');
  v_event_id TEXT := NULLIF(BTRIM(COALESCE(p_google_event_id, '')), '');
  v_cita_uuid UUID;
BEGIN
  IF v_cita_id_txt IS NULL OR v_cita_id_txt !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN jsonb_build_object('ok', FALSE, 'error', 'UUID de cita inválido.');
  END IF;

  v_cita_uuid := v_cita_id_txt::UUID;

  UPDATE citas
  SET google_event_id = v_event_id
  WHERE id = v_cita_uuid;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'error', 'Cita no encontrada.');
  END IF;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'cita_id', v_cita_uuid,
    'google_event_id', v_event_id
  );
END;
$$;
