#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT=1933
PID_FILE="${ROOT_DIR}/.openviking-server.pid"
LOG_FILE="${ROOT_DIR}/openviking-server.log"
DATA_DIR="${ROOT_DIR}/db"

export OPENVIKING_CONFIG_FILE="${ROOT_DIR}/ov.conf"
export OPENVIKING_CLI_CONFIG_FILE="${ROOT_DIR}/ovcli.conf"

setup_storage() {
  mkdir -p "${DATA_DIR}"
  if [ -f "${OPENVIKING_CONFIG_FILE}" ]; then
    if grep -q '"workspace"' "${OPENVIKING_CONFIG_FILE}"; then
      if grep -q '"workspace": "./data"' "${OPENVIKING_CONFIG_FILE}"; then
        sed -i '' "s|\"workspace\": \"./data\"|\"workspace\": \"./db\"|g" "${OPENVIKING_CONFIG_FILE}"
      elif ! grep -q '"workspace": "./db"' "${OPENVIKING_CONFIG_FILE}"; then
        sed -i '' "s|\"workspace\": \".*\"|\"workspace\": \"./db\"|g" "${OPENVIKING_CONFIG_FILE}"
      fi
    fi
  fi
}

activate_venv() {
  if [ -f "${ROOT_DIR}/.venv/bin/activate" ]; then
    source "${ROOT_DIR}/.venv/bin/activate"
  fi
}

require_config() {
  if [ ! -f "${OPENVIKING_CONFIG_FILE}" ]; then
    echo "Error: ov.conf not found at ${OPENVIKING_CONFIG_FILE}"
    exit 1
  fi
}

pid_running() {
  if [ -f "${PID_FILE}" ]; then
    local pid
    pid="$(cat "${PID_FILE}" 2>/dev/null || true)"
    if [ -n "${pid}" ] && kill -0 "${pid}" >/dev/null 2>&1; then
      return 0
    fi
  fi
  return 1
}

port_pids() {
  lsof -ti tcp:"${PORT}" -sTCP:LISTEN 2>/dev/null || true
}

start_server() {
  require_config
  activate_venv
  setup_storage

  if pid_running; then
    echo "Already running (PID: $(cat "${PID_FILE}"))"
    exit 0
  fi

  local in_use
  in_use="$(port_pids)"
  if [ -n "${in_use}" ]; then
    echo "Port ${PORT} is already in use (PID: ${in_use})"
    exit 1
  fi

  echo "Using config: ${OPENVIKING_CONFIG_FILE}"
  echo "Starting OpenViking Server on port ${PORT}..."
  nohup openviking-server --config "${OPENVIKING_CONFIG_FILE}" --port "${PORT}" \
    > "${LOG_FILE}" 2>&1 &
  echo $! > "${PID_FILE}"
  echo "Started (PID: $(cat "${PID_FILE}"))"
}

stop_server() {
  local stopped=0
  if pid_running; then
    local pid
    pid="$(cat "${PID_FILE}")"
    kill "${pid}" >/dev/null 2>&1 || true
    for _ in {1..10}; do
      if ! kill -0 "${pid}" >/dev/null 2>&1; then
        stopped=1
        break
      fi
      sleep 0.5
    done
    if [ "${stopped}" -eq 0 ]; then
      kill -9 "${pid}" >/dev/null 2>&1 || true
    fi
    rm -f "${PID_FILE}"
  fi

  local extra_pids
  extra_pids="$(port_pids)"
  if [ -n "${extra_pids}" ]; then
    kill ${extra_pids} >/dev/null 2>&1 || true
  fi

  echo "Stopped"
}

status_server() {
  if pid_running; then
    echo "Running (PID: $(cat "${PID_FILE}"), port: ${PORT})"
    exit 0
  fi

  local in_use
  in_use="$(port_pids)"
  if [ -n "${in_use}" ]; then
    echo "Port ${PORT} in use (PID: ${in_use})"
    exit 0
  fi

  echo "Stopped"
}

restart_server() {
  stop_server
  start_server
}

case "${1:-}" in
  start)
    start_server
    ;;
  stop)
    stop_server
    ;;
  status)
    status_server
    ;;
  restart)
    restart_server
    ;;
  *)
    echo "Usage: $0 {start|stop|status|restart}"
    exit 1
    ;;
esac
