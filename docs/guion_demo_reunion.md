# Guía de Configuración y Guion de Demo — Prototipo Funcional (n8n + Gemini + Postgres + Google Calendar)

Esta guía explica paso a paso cómo levantar el **prototipo demo** en `http://localhost:5678` (zona horaria **`America/Guayaquil`**) y probar los escenarios clave antes de la reunión comercial.

---

## 1. Preparar las 3 credenciales en n8n

> **Importante:** entra siempre a n8n usando **`http://localhost:5678`** (no `127.0.0.1`), para que el callback OAuth2 de Google reconozca tu sesión.

En **Credentials → Create Credential** crea:

### A) `Postgres` (`Clinica Demo Postgres`)
- **Host:** `postgres` *(nombre del servicio dentro de Docker)*
- **Database:** `clinica_demo`
- **User:** `n8n_admin`
- **Password:** la definida en `.env` (en el archivo de desarrollo inicial: `dental_proto_local_2026`)
- **Port:** `5432`
- **SSL:** `Disable`

*(Para conectarte desde Windows con DBeaver o pgAdmin, usa Host `localhost` y Puerto `5433`.)*

### B) `Google Gemini(PaLM) Api`
1. Crea tu API Key gratuita en `https://aistudio.google.com/apikey`.
2. Pégala en **API Key** dejando **Host** por defecto (`https://generativelanguage.googleapis.com`).
3. El flujo usa **`models/gemini-3.5-flash-lite`**.

### C) `Google Calendar OAuth2 API`
1. En **https://calendar.google.com**, crea 2 calendarios en zona horaria `(GMT-05:00) Hora de Ecuador`:
   - `Consultorio 1 - Sede Centro`
   - `Consultorio 2 - Sede Norte`
   Copia el **ID de calendario** (`...@group.calendar.google.com`) de cada uno.
2. En **https://console.cloud.google.com**:
   - Crea un proyecto (ej. `Agente Dental Demo`) y habilita **Google Calendar API**.
   - En **Pantalla de consentimiento de OAuth / Público**, configúralo como **Externo (Testing)** y agrega tu correo Gmail en **Usuarios de prueba (Test users)**.
   - En **Credenciales / Clientes**, crea un cliente **Aplicación web** con URI de redireccionamiento autorizado: `http://localhost:5678/rest/oauth2-credential/callback`.
3. Pega **Client ID** (`.apps.googleusercontent.com`) y **Client Secret** (`GOCSPX-...`) en n8n y haz clic en **Sign in with Google**.

---

## 2. Guardar los Calendar IDs en PostgreSQL

Reemplaza los placeholders en la tabla `sedes` de `clinica_demo` (por SQL o directamente desde DBeaver):

```sql
UPDATE sedes
SET google_calendar_id = 'TU_ID_CONSULTORIO_1@group.calendar.google.com'
WHERE codigo = 'consultorio_1';

UPDATE sedes
SET google_calendar_id = 'TU_ID_CONSULTORIO_2@group.calendar.google.com'
WHERE codigo = 'consultorio_2';
```

---

## 3. Importar y publicar los 3 workflows en n8n

1. **Sub-workflow de agenda:**
   - Crea un workflow nuevo → menú **`...` → Import JSON** → `n8n/sub_consultar_agenda_gcal.json`.
   - Asigna `Clinica Demo Postgres` en **`Obtener slots y calendarios (Postgres)`** y `Google Calendar account` en **`Leer eventos Google Calendar`**.
   - Haz clic en **Save** y luego en **`Publish`** *(obligatorio para que `WF1` pueda invocarlo)*.

2. **Sub-workflow de citas:**
   - Crea un workflow nuevo → menú **`...` → Import JSON** → `n8n/sub_gestionar_cita_gcal.json`.
   - Asigna `Clinica Demo Postgres` en los nodos Postgres (`Ejecutar accion en Postgres`, `Guardar google_event_id`, `Guardar nuevo google_event_id`) y `Google Calendar account` en los 4 nodos de Google Calendar.
   - Haz clic en **Save** y luego en **`Publish`**.

3. **Agente principal (`WF1`):**
   - Crea un workflow nuevo → menú **`...` → Import JSON** → `n8n/wf1_prototipo_chat_gcal.json`.
   - Verifica las credenciales en `Google Gemini Flash`, `Memoria Postgres`, `consultar_catalogo` y `derivar_emergencia`.
   - Abre **`consultar_agenda`**:
     - Selecciona **`SUB - Consultar Agenda (Postgres + Google Calendar)`** en **Workflow**.
     - Verifica que los 5 campos en **Workflow Inputs** tengan activadas las chispitas ✨ (`$fromAI(...)`).
   - Abre **`gestionar_cita`**:
     - Selecciona **`SUB - Gestionar Cita (Postgres + Google Calendar)`** en **Workflow**.
     - Verifica que **`session_id`** tenga la expresión `={{ $('When chat message received').item.json.sessionId }}` y los otros 9 campos tengan activadas las chispitas ✨ (`$fromAI(...)`).
   - Haz clic en **Save**.

---

## 4. Guion de pruebas para la reunión (pantalla dividida Chat + Google Calendar)

Haz clic en **Open chat** en `WF1` y prueba estos 4 escenarios con **Google Calendar** abierto al lado:

### Escenario 1: Bloqueo manual + disponibilidad multi-sede (Propuesta PDF, pág. 5)
- Crea un evento manual en **Consultorio 1** (ej. próximo lunes `15:00–16:00`, *"Reunión interna"*).
- Escribe en el chat:
  > Hola, quisiera sacar una cita esta semana por la tarde, ¿en cuál de sus consultorios tienen espacio para evaluación?
- El agente cruzará Postgres + Google Calendar, se saltará las `15:00` del lunes y propondrá horarios libres reales por sede.
- Elige un horario, entrega tu **nombre completo** y **teléfono** cuando los pida y verifica cómo aparece la cita al instante en Google Calendar con la dirección y enlace de Maps en el chat.

### Escenario 2: Catálogo y restricciones por sede
- Escribe:
  > ¿Cuánto cuesta el blanqueamiento dental LED y lo hacen en el Consultorio 2?
- El agente consultará `consultar_catalogo`, indicará el rango en USD (`$120–$160 USD`, 60 min, requiere evaluación previa) y aclarará que solo está disponible en **Consultorio 1 - Sede Centro**.

### Escenario 3: Reprogramar o cancelar en vivo
- Escribe:
  > ¿Puedo cambiar mi cita para otro horario libre, o cancelarla?
- Al reprogramar o cancelar, el evento se mueve o se elimina automáticamente en Google Calendar y se actualiza en `citas`.

### Escenario 4: Derivación de emergencia y pausa automática del bot
- Inicia una sesión nueva (flechita junto a `Session:...`) y escribe:
  > Ayuda, se me partió una muela hace una hora, tengo mucho dolor e hinchazón en la cara. Soy Andrea Ruiz, mi número es +593987654321.
- El agente registrará la alerta en `derivaciones_emergencia`, pondrá `estado_bot = 'pausado'` en `pacientes` y confirmará la transferencia prioritaria al Dr. Carlos Mendoza.

### Comandos rápidos de verificación en PostgreSQL (o desde DBeaver en `localhost:5433`)

```powershell
docker exec dental_postgres psql -U n8n_admin -d clinica_demo -c "SELECT p.nombre_completo, s.nombre AS sede, c.fecha_inicio AT TIME ZONE 'America/Guayaquil' AS hora_guayaquil, c.estado, c.google_event_id FROM citas c JOIN pacientes p ON p.id = c.paciente_id JOIN sedes s ON s.id = c.sede_id ORDER BY c.created_at DESC LIMIT 5;"
```

```powershell
docker exec dental_postgres psql -U n8n_admin -d clinica_demo -c "SELECT p.nombre_completo, p.estado_bot, d.nivel_urgencia, d.resumen_para_doctor, d.notificado_a FROM derivaciones_emergencia d JOIN pacientes p ON p.id = d.paciente_id ORDER BY d.created_at DESC LIMIT 3;"
```
