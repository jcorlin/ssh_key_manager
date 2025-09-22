#!/bin/bash

set -euo pipefail

KEY_DIR_BASE="$HOME/.ssh"
KEY_AGE_LIMIT_DAYS=365
OLD_KEYS_DIR="$KEY_DIR_BASE/old_keys"

KEY_TYPES=("rsa" "ed25519")

print_usage() {
  echo "Usage: $0 [OPTIONS] --app <app_name>"
  echo ""
  echo "Options:"
  echo "  -c, --create      Create new dedicated SSH keypairs (RSA + ed25519) for the app"
  echo "  -k, --check       Check if the keypairs are older than 1 year"
  echo "  -r, --refresh     Rotate the keypairs if older than 1 year"
  echo "  -a, --app NAME    Specify the app name (required)"
  echo "  -h, --help        Show this help message"
  exit 1
}

check_key_age() {
  local key_file="$1"
  if [ ! -f "$key_file" ]; then
    echo "Key not found: $key_file"
    return 2
  fi

  local created_epoch
  if stat --version >/dev/null 2>&1; then
    # GNU stat (Linux)
    created_epoch=$(stat -c %Y "$key_file")
  else
    # BSD stat (macOS)
    created_epoch=$(stat -f %B "$key_file")
  fi

  local now_epoch
  now_epoch=$(date +%s)
  local age_days=$(( (now_epoch - created_epoch) / 86400 ))

  if (( age_days > KEY_AGE_LIMIT_DAYS )); then
    echo "🔴 $key_file is older than 1 year ($age_days days)"
    return 1
  else
    echo "🟢 $key_file is valid and $age_days days old"
    return 0
  fi
}

create_key() {
  local key_type="$1"
  local key_file="$2"

  echo "🔧 Creating $key_type key for $APP_NAME"
  mkdir -p "$APP_KEY_DIR"

  case "$key_type" in
    rsa)
      ssh-keygen -t rsa -b 4096 -f "$key_file" -N "" -C "$APP_NAME-$key_type"
      ;;
    ed25519)
      ssh-keygen -t ed25519 -f "$key_file" -N "" -C "$APP_NAME-$key_type"
      ;;
    *)
      echo "❌ Unsupported key type: $key_type"
      exit 3
      ;;
  esac

  echo "✅ $key_type key created: $key_file"
}

rotate_key() {
  local key_type="$1"
  local key_file="$2"

  local datestamp
  datestamp=$(date +%Y%m%d)
  local backup_dir="$APP_KEY_DIR/old_keys/$datestamp"

  echo "♻️ Rotating $key_type key for $APP_NAME"

  if [ -f "$key_file" ] || [ -f "$key_file.pub" ]; then
    mkdir -p "$backup_dir"
    echo "📦 Archiving existing $key_type keys to $backup_dir"
    [ -f "$key_file" ] && cp "$key_file" "$backup_dir/"
    [ -f "$key_file.pub" ] && cp "$key_file.pub" "$backup_dir/"
  else
    echo "DEBUG: No existing $key_type key files found, skipping archive."
  fi

  create_key "$key_type" "$key_file"
  echo "📢 New $key_type public key:"
  cat "$key_file.pub"
}


# --- Parse args ---
ACTION=""
APP_NAME=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--create) ACTION="create"; shift ;;
    -k|--check) ACTION="check"; shift ;;
    -r|--refresh) ACTION="refresh"; shift ;;
    -a|--app) APP_NAME="$2"; shift 2 ;;
    -h|--help) print_usage ;;
    *) echo "❌ Unknown option: $1"; print_usage ;;
  esac
done

if [[ -z "$ACTION" || -z "$APP_NAME" ]]; then
  echo "❌ Missing required options"
  print_usage
fi

APP_KEY_DIR="$KEY_DIR_BASE/$APP_NAME"

# Guard: don't allow any use of ~/.ssh/id_rsa
if [[ "$APP_NAME" =~ (^|/)id_rsa($|[^a-zA-Z0-9_]) ]]; then
  echo "❌ Refusing to manage or modify ~/.ssh/id_rsa or its variants"
  exit 99
fi

# --- Main execution ---
for key_type in "${KEY_TYPES[@]}"; do
  APP_KEY_FILE="$APP_KEY_DIR/${APP_NAME}_${key_type}_key"

  case "$ACTION" in
    create)
      if [ -f "$APP_KEY_FILE" ]; then
        echo "⚠️ $key_type key already exists at $APP_KEY_FILE"
      else
        create_key "$key_type" "$APP_KEY_FILE"
      fi
      ;;
    check)
      check_key_age "$APP_KEY_FILE" || true
      ;;
    refresh)
      if check_key_age "$APP_KEY_FILE"; then
        echo "🟢 $key_type key is still valid."
        read -rp "❓ Rotate $key_type anyway? [y/N]: " confirm
        if [[ "$confirm" =~ ^[Yy]$ ]]; then
          rotate_key "$key_type" "$APP_KEY_FILE"
        else
          echo "↩️  Skipping $key_type rotation."
        fi
      else
        rotate_key "$key_type" "$APP_KEY_FILE"
      fi
      ;;
    *)
      print_usage
      ;;
  esac
done
