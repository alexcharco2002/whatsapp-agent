# Arquitectura del Demo y Frontera vs. Producción

Este documento resume la arquitectura actual del **prototipo funcional (Fase A)** y la diferencia explícita respecto a la implementación en **producción (Fase C)** para presentar con claridad en la reunión comercial.

---

## 1. Arquitectura actual del Demo (Fase A)

```mermaid
flowchart LR
    U["Paciente (Chat Demo n8n)"] --> CT["When chat message received"]
    CT --> AG["Agente Dental IA (Gemini 3.5 Flash Lite)"]
    MEM["Memoria Postgres (n8n_chat_histories)"] <--> AG
    AG --> T1["consultar_catalogo (Postgres)"]
    AG --> T2["consultar_agenda (Sub-Workflow)"]
    AG --> T3["gestionar_cita (Sub-Workflow)"]
    AG --> T4["derivar_emergencia (Postgres)"]

    T2 --> PG1["fn_consultar_disponibilidad"]
    T2 --> GC1["Google Calendar API (Leer eventos)"]
    T2 --> MIX["Cruce real sin solapamientos"]

    T3 --> PG2["fn_gestionar_cita"]
    T3 --> GC2["Google Calendar API (Crear / Borrar)"]
    GC2 --> PG3["fn_guardar_google_event_id"]
```

---

## 2. Modelo de datos y lógica SQL (`sql/`)

El esquema (`sql/schema.sql`) está diseñado para funcionar en el prototipo y servir de base directa para el futuro sistema web **Clinident**:

- **Catálogo y operación multi-sede:** `sedes`, `doctores`, `horarios_atencion`, `servicios`, `sede_servicios`.
- **Atención y agenda:** `pacientes` (con `estado_bot` y `bot_pausado_hasta`), `citas` (vinculada a `google_event_id` y banderas de recordatorios `recordatorio_24h_enviado`, `recordatorio_2h_enviado`, `seguimiento_post_enviado`), `historial_chats` y `derivaciones_emergencia`.
- **Vistas de apoyo:** `v_catalogo_sedes` y `v_resumen_citas_por_sede`.
- **5 funciones determinísticas (`sql/functions_agente.sql`):**
  1. `fn_consultar_catalogo` — devuelve sedes, horarios generales, precios USD y disponibilidad por sede.
  2. `fn_consultar_disponibilidad` — calcula bloques libres en `America/Guayaquil` evitando días pasados y citas existentes, y entrega los `google_calendar_id` activos para cruzar con Google Calendar.
  3. `fn_gestionar_cita` — ejecuta `listar`, `agendar`, `reprogramar` y `cancelar` validando sede, horario de atención y solapamientos.
  4. `fn_derivar_emergencia` — registra la urgencia con el resumen clínico para el doctor y pausa el bot (`estado_bot = 'pausado'`) durante 4 horas.
  5. `fn_guardar_google_event_id` — guarda el ID del evento creado en Google Calendar para permitir reprogramaciones y cancelaciones sincronizadas.

---

## 3. Qué incluye el Demo vs. qué requiere Producción

| Capacidad | Demo actual (Fase A) | Producción (Fase C post-cierre) |
|---|---|---|
| **Canal de entrada** | Chat integrado de n8n (`Chat Trigger`) | **WhatsApp Cloud API** oficial de Meta + Webhook HTTPS + buffer de agrupación de mensajes (4–6 s) |
| **Motor de IA** | `models/gemini-3.5-flash-lite` (tier gratuito pruebas) | Gemini Flash / GPT-4o-mini con facturación activa y límites configurados |
| **Agenda multi-sede** | 2 calendarios reales de Google Calendar + Postgres | N calendarios reales (o **Cal.com** si algún médico exige iCloud/Apple puro sin cuenta Google) |
| **Catálogo y emergencias** | Datos demo en PostgreSQL + pausa `estado_bot` en BD | Datos reales del cliente + alerta inmediata por WhatsApp/Telegram/Email al dueño + pausa real en el webhook entrante |
| **Recordatorios y seguimiento** | Banderas listas en tabla `citas` | **WF 2** (Cron 24 h / 2 h antes con plantillas Utility aprobadas por Meta) y **WF 3** (seguimiento post-cita / inasistencias) |
| **Métricas y reportes** | Vista SQL `v_resumen_citas_por_sede` | **WF 4** (reporte periódico automático por sede o tablero en Nivel 3 / Clinident) |
| **Infraestructura** | Docker Desktop local (`localhost:5678` y `5433`) | VPS en la nube con dominio propio, certificado SSL/HTTPS, respaldos automáticos de Postgres y monitoreo |
