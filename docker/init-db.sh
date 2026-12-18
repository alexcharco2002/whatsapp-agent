#!/bin/sh
set -eu

CLINICA_DB_NAME="${CLINICA_DB:-clinica_demo}"

echo "[init-db] Verificando base de datos '${CLINICA_DB_NAME}'..."

DB_EXISTS="$(psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -tAc "SELECT 1 FROM pg_database WHERE datname = '${CLINICA_DB_NAME}'")"
if [ "${DB_EXISTS}" != "1" ]; then
  echo "[init-db] Creando base de datos '${CLINICA_DB_NAME}'..."
  psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"${CLINICA_DB_NAME}\";"
else
  echo "[init-db] La base de datos '${CLINICA_DB_NAME}' ya existe."
fi

echo "[init-db] Aplicando /sql/schema.sql en '${CLINICA_DB_NAME}'..."
psql -U "${POSTGRES_USER}" -d "${CLINICA_DB_NAME}" -v ON_ERROR_STOP=1 -f /sql/schema.sql

echo "[init-db] Aplicando /sql/seed_demo.sql en '${CLINICA_DB_NAME}'..."
psql -U "${POSTGRES_USER}" -d "${CLINICA_DB_NAME}" -v ON_ERROR_STOP=1 -f /sql/seed_demo.sql

echo "[init-db] Aplicando /sql/functions_agente.sql en '${CLINICA_DB_NAME}'..."
psql -U "${POSTGRES_USER}" -d "${CLINICA_DB_NAME}" -v ON_ERROR_STOP=1 -f /sql/functions_agente.sql

echo "[init-db] Inicializacion completada con exito."
