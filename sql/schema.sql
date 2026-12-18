-- ============================================================================
-- Esquema PostgreSQL / Supabase — Agente Inteligente de WhatsApp (Proyecto 1)
-- Diseñado para prototipo en n8n y futura integración con el sistema Clinident
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- Función auxiliar para actualizar automáticamente la columna updated_at
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ----------------------------------------------------------------------------
-- 1. Sedes / Consultorios
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sedes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  codigo TEXT UNIQUE NOT NULL,
  nombre TEXT NOT NULL,
  direccion TEXT NOT NULL,
  referencia TEXT,
  ciudad TEXT,
  telefono TEXT,
  google_maps_url TEXT,
  latitud NUMERIC(9,6),
  longitud NUMERIC(9,6),
  google_calendar_id TEXT,
  zona_horaria TEXT NOT NULL DEFAULT 'America/Guayaquil',
  activa BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 2. Doctores / Especialistas
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS doctores (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  codigo TEXT UNIQUE NOT NULL,
  nombre_completo TEXT NOT NULL,
  especialidad TEXT NOT NULL,
  telefono_emergencias TEXT NOT NULL,
  email TEXT,
  activo BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 3. Horarios de atención por sede y doctor (ISO: 1=Lunes .. 7=Domingo)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS horarios_atencion (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sede_id UUID NOT NULL REFERENCES sedes(id) ON DELETE CASCADE,
  doctor_id UUID NOT NULL REFERENCES doctores(id) ON DELETE CASCADE,
  dia_semana SMALLINT NOT NULL CHECK (dia_semana BETWEEN 1 AND 7),
  hora_inicio TIME NOT NULL,
  hora_fin TIME NOT NULL,
  duracion_bloque_min INTEGER NOT NULL DEFAULT 30 CHECK (duracion_bloque_min > 0),
  activo BOOLEAN NOT NULL DEFAULT TRUE,
  CHECK (hora_fin > hora_inicio),
  UNIQUE (sede_id, doctor_id, dia_semana, hora_inicio)
);

-- ----------------------------------------------------------------------------
-- 4. Catálogo de servicios y tratamientos
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS servicios (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  codigo TEXT UNIQUE NOT NULL,
  nombre TEXT NOT NULL,
  categoria TEXT NOT NULL,
  descripcion TEXT NOT NULL,
  duracion_min INTEGER NOT NULL CHECK (duracion_min > 0),
  precio_desde NUMERIC(10,2),
  precio_hasta NUMERIC(10,2),
  moneda TEXT NOT NULL DEFAULT 'USD',
  requiere_evaluacion_previa BOOLEAN NOT NULL DEFAULT FALSE,
  condiciones TEXT,
  activo BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 5. Disponibilidad y condiciones de servicios por sede
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sede_servicios (
  sede_id UUID NOT NULL REFERENCES sedes(id) ON DELETE CASCADE,
  servicio_id UUID NOT NULL REFERENCES servicios(id) ON DELETE CASCADE,
  disponible BOOLEAN NOT NULL DEFAULT TRUE,
  notas_sede TEXT,
  PRIMARY KEY (sede_id, servicio_id)
);

-- ----------------------------------------------------------------------------
-- 6. Pacientes (controla también si el bot está activo o pausado por humano)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS pacientes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  telefono_whatsapp TEXT UNIQUE NOT NULL,
  nombre_completo TEXT,
  telefono_contacto TEXT,
  email TEXT,
  sede_preferida_id UUID REFERENCES sedes(id) ON DELETE SET NULL,
  estado_bot TEXT NOT NULL DEFAULT 'activo' CHECK (estado_bot IN ('activo', 'pausado')),
  bot_pausado_hasta TIMESTAMPTZ,
  notas TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 7. Citas (vinculadas a Google Calendar y listas para Clinident)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS citas (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  paciente_id UUID NOT NULL REFERENCES pacientes(id) ON DELETE RESTRICT,
  sede_id UUID NOT NULL REFERENCES sedes(id) ON DELETE RESTRICT,
  doctor_id UUID NOT NULL REFERENCES doctores(id) ON DELETE RESTRICT,
  servicio_id UUID REFERENCES servicios(id) ON DELETE SET NULL,
  fecha_inicio TIMESTAMPTZ NOT NULL,
  fecha_fin TIMESTAMPTZ NOT NULL,
  estado TEXT NOT NULL DEFAULT 'confirmada' CHECK (
    estado IN ('pendiente', 'confirmada', 'reprogramada', 'cancelada', 'completada', 'no_asistio')
  ),
  motivo_consulta TEXT,
  google_event_id TEXT,
  origen TEXT NOT NULL DEFAULT 'whatsapp_agente' CHECK (
    origen IN ('whatsapp_agente', 'chat_prototipo', 'manual', 'clinident')
  ),
  recordatorio_24h_enviado BOOLEAN NOT NULL DEFAULT FALSE,
  recordatorio_2h_enviado BOOLEAN NOT NULL DEFAULT FALSE,
  seguimiento_post_enviado BOOLEAN NOT NULL DEFAULT FALSE,
  motivo_cancelacion TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (fecha_fin > fecha_inicio)
);

-- ----------------------------------------------------------------------------
-- 8. Historial centralizado de chats por paciente, sesión y sede
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS historial_chats (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  paciente_id UUID REFERENCES pacientes(id) ON DELETE SET NULL,
  sede_id UUID REFERENCES sedes(id) ON DELETE SET NULL,
  session_id TEXT NOT NULL,
  rol TEXT NOT NULL CHECK (rol IN ('paciente', 'agente', 'humano', 'sistema')),
  mensaje TEXT NOT NULL,
  intencion_detectada TEXT,
  servicio_consultado_id UUID REFERENCES servicios(id) ON DELETE SET NULL,
  canal TEXT NOT NULL DEFAULT 'chat_prototipo' CHECK (canal IN ('chat_prototipo', 'whatsapp')),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 9. Derivaciones de emergencia al especialista / dueño
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS derivaciones_emergencia (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  paciente_id UUID REFERENCES pacientes(id) ON DELETE SET NULL,
  sede_id UUID REFERENCES sedes(id) ON DELETE SET NULL,
  doctor_id UUID REFERENCES doctores(id) ON DELETE SET NULL,
  nivel_urgencia TEXT NOT NULL DEFAULT 'alta' CHECK (nivel_urgencia IN ('alta', 'media')),
  motivo TEXT NOT NULL,
  resumen_para_doctor TEXT NOT NULL,
  estado TEXT NOT NULL DEFAULT 'pendiente' CHECK (estado IN ('pendiente', 'atendida', 'cerrada')),
  notificado_a TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  atendida_at TIMESTAMPTZ
);

-- ----------------------------------------------------------------------------
-- Índices
-- ----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_citas_sede_fecha ON citas (sede_id, fecha_inicio);
CREATE INDEX IF NOT EXISTS idx_citas_estado_fecha ON citas (estado, fecha_inicio);
CREATE INDEX IF NOT EXISTS idx_citas_paciente ON citas (paciente_id, fecha_inicio DESC);
CREATE INDEX IF NOT EXISTS idx_historial_session_created ON historial_chats (session_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_horarios_sede_dia ON horarios_atencion (sede_id, dia_semana);
CREATE INDEX IF NOT EXISTS idx_emergencias_estado ON derivaciones_emergencia (estado, created_at DESC);

-- ----------------------------------------------------------------------------
-- Triggers de updated_at
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_sedes_updated_at ON sedes;
CREATE TRIGGER trg_sedes_updated_at
  BEFORE UPDATE ON sedes
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

DROP TRIGGER IF EXISTS trg_doctores_updated_at ON doctores;
CREATE TRIGGER trg_doctores_updated_at
  BEFORE UPDATE ON doctores
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

DROP TRIGGER IF EXISTS trg_servicios_updated_at ON servicios;
CREATE TRIGGER trg_servicios_updated_at
  BEFORE UPDATE ON servicios
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

DROP TRIGGER IF EXISTS trg_pacientes_updated_at ON pacientes;
CREATE TRIGGER trg_pacientes_updated_at
  BEFORE UPDATE ON pacientes
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

DROP TRIGGER IF EXISTS trg_citas_updated_at ON citas;
CREATE TRIGGER trg_citas_updated_at
  BEFORE UPDATE ON citas
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- Vistas de consulta para herramientas del Agente y métricas (WF 4)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_catalogo_sedes AS
SELECT
  s.codigo AS sede_codigo,
  s.nombre AS sede_nombre,
  s.direccion AS sede_direccion,
  s.google_maps_url,
  sv.codigo AS servicio_codigo,
  sv.nombre AS servicio_nombre,
  sv.categoria,
  sv.descripcion,
  sv.duracion_min,
  sv.precio_desde,
  sv.precio_hasta,
  sv.moneda,
  sv.requiere_evaluacion_previa,
  sv.condiciones,
  ss.disponible,
  ss.notas_sede
FROM sedes s
JOIN sede_servicios ss ON ss.sede_id = s.id
JOIN servicios sv ON sv.id = ss.servicio_id
WHERE s.activa = TRUE
  AND sv.activo = TRUE;

CREATE OR REPLACE VIEW v_resumen_citas_por_sede AS
SELECT
  s.codigo AS sede_codigo,
  s.nombre AS sede_nombre,
  c.estado,
  COUNT(*) AS total_citas,
  MIN(c.fecha_inicio) AS primera_cita,
  MAX(c.fecha_inicio) AS ultima_cita
FROM sedes s
LEFT JOIN citas c ON c.sede_id = s.id
GROUP BY s.codigo, s.nombre, c.estado;
