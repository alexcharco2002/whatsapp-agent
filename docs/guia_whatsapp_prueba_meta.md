# Guía de Prueba en WhatsApp Real (Número de Prueba gratuito de Meta)

Esta guía te permite probar tu agente dental desde tu **WhatsApp real** usando el **Número de Prueba oficial de Meta**, **sin borrar ni tocar tu cuenta de WhatsApp Business del celular**.

---

## Requisitos previos

- Tener funcionando el entorno local en Docker (`dental_postgres` y `dental_n8n`).
- Tener los 2 sub-workflows (`SUB - Consultar Agenda` y `SUB - Gestionar Cita`) ya importados y **publicados (`Published`)** en n8n.
- Cuenta de Facebook / Meta para entrar a `https://developers.facebook.com`.

---

## Paso 1: Levantar el túnel HTTPS de Cloudflare (en Docker)

Meta exige una URL pública **`https://`** para entregar los mensajes al webhook de n8n (no acepta `http://localhost:5678`).

En PowerShell, dentro de esta carpeta, ejecuta:

```powershell
docker-compose --profile tunnel up -d cloudflared
```

Obtén la URL `https://....trycloudflare.com` generada:

```powershell
docker logs dental_tunnel
```

Busca una línea parecida a:
```text
https://random-words-here.trycloudflare.com
```

---

## Paso 2: Configurar `N8N_WEBHOOK_URL` en `.env` y recargar n8n

1. Abre `.env` y reemplaza la línea `N8N_WEBHOOK_URL` por tu URL del túnel **con `/` al final**:
   ```env
   N8N_WEBHOOK_URL=https://random-words-here.trycloudflare.com/
   ```
2. Recarga solo el contenedor de `n8n` **(sin `-v`, para no perder tus workflows ni credenciales)**:
   ```powershell
   docker-compose up -d n8n
   ```

> **Nota:** mientras hagas pruebas con WhatsApp, deja el túnel encendido. Si reinicias `dental_tunnel`, Cloudflare asignará una URL nueva y deberás actualizar `N8N_WEBHOOK_URL`.

---

## Paso 3: Crear la App y activar el Número de Prueba en Meta

1. Entra a **https://developers.facebook.com** → **My Apps → Create App**.
2. Selecciona **Other** → **Business** (o el flujo de app de negocio), ponle nombre (ej. `Agente Dental Demo`) y créala.
3. Agrega el producto **WhatsApp** (*Set up*).
4. En **WhatsApp → API Setup**:
   - Verás el **Número de prueba** (*From*) que Meta te regala.
   - En **To → Manage phone number list**, agrega **tu número personal de WhatsApp** (ej. `+593...`) y escribe el código de verificación que te llega por WhatsApp.
   - Copia estos 2 datos:
     - **Temporary access token** *(dura 24 horas; para producción luego se crea un System User Token permanente)*.
     - **WhatsApp Business Account ID**.
5. En **App Settings → Basic**, copia estos 2 datos:
   - **App ID**
   - **App Secret** *(haz clic en Show)*.

---

## Paso 4: Crear las 2 credenciales de WhatsApp en n8n

Entra a **`http://localhost:5678/home/credentials`** y crea:

1. **`WhatsApp OAuth API`** *(la usa `WhatsApp Trigger` para recibir mensajes y registrar el webhook automáticamente)*:
   - **Client ID:** pega tu **App ID** de Meta.
   - **Client Secret:** pega tu **App Secret** de Meta.
   - Guarda con **Save**.

2. **`WhatsApp API`** *(la usa el nodo `WhatsApp Business Cloud` para enviar respuestas)*:
   - **Access Token:** pega tu **Temporary access token** de Meta.
   - **Business Account ID:** pega tu **WhatsApp Business Account ID**.
   - Guarda con **Save**.

---

## Paso 5: Importar y publicar `n8n/wf1_whatsapp_cloud.json`

1. En n8n, crea un workflow nuevo → menú **`...` → Import JSON** → selecciona `n8n/wf1_whatsapp_cloud.json`.
2. Asigna tus credenciales en los nodos:
   - **`WhatsApp Trigger`** → `WhatsApp OAuth API`.
   - **`Aviso solo texto (WhatsApp)`** y **`Responder por WhatsApp`** → `WhatsApp API`.
   - **`Google Gemini Flash`** → `Google Gemini(PaLM) Api account`.
   - **`Verificar estado del bot (Postgres)`**, **`Memoria Postgres`**, **`consultar_catalogo`** y **`derivar_emergencia`** → `Postgres account`.
3. Abre **`consultar_agenda`**:
   - Selecciona **`SUB - Consultar Agenda (Postgres + Google Calendar)`** en **Workflow**.
   - Verifica que los 5 campos en **Workflow Inputs** tengan activadas las chispitas ✨ (`$fromAI(...)`).
4. Abre **`gestionar_cita`**:
   - Selecciona **`SUB - Gestionar Cita (Postgres + Google Calendar)`** en **Workflow**.
   - Verifica que **`session_id`** tenga la expresión `={{ $('Normalizar mensaje WhatsApp').first().json.session_id }}` y los otros 9 campos tengan activadas las chispitas ✨ (`$fromAI(...)`).
5. Haz clic en **Save** y luego en **`Publish`** *(al publicar, n8n registra automáticamente el webhook en tu app de Meta)*.

---

## Paso 6: Probar desde tu WhatsApp real

1. En Meta (`WhatsApp → API Setup`), copia el **Número de prueba** o envía el primer saludo *hello_world* a tu celular desde el botón **Send message**.
2. Respóndele desde tu WhatsApp real:
   > Hola, quiero una evaluación esta semana por la tarde, ¿qué horarios tienen?
3. Verás la respuesta real del agente en tu WhatsApp, el registro en PostgreSQL (`pacientes`, `citas`, `n8n_chat_histories`) y el evento creado en vivo en **Google Calendar**.
4. También puedes probar enviar un audio: el agente responderá amablemente pidiendo texto, y si reportas una emergencia pausará el bot (`estado_bot = 'pausado'`) y dejará de contestar en el siguiente mensaje para no interferir con el doctor.

---

## Cómo apagar el túnel al terminar de probar

1. Detén el contenedor del túnel:
   ```powershell
   docker-compose --profile tunnel stop cloudflared
   ```
2. Vuelve `N8N_WEBHOOK_URL=http://localhost:5678/` en `.env` y recarga n8n:
   ```powershell
   docker-compose up -d n8n
   ```
