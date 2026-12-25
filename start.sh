#!/usr/bin/env bash
set -euo pipefail

# ---- Config you can override with env vars in the Runpod template later ----
: "${COMFYUI_PORT:=8188}"
: "${FILEBROWSER_PORT:=8080}"
# : "${JUPYTER_PORT:=8888}"
: "${UPDATE_CUSTOM_NODES:=false}"
# : "${FILEBROWSER_PASSWORD:=adminadmin12}"
: "${FILEBROWSER_PASSWORD:?FILEBROWSER_PASSWORD must be set in the RunPod template}"

export HF_HOME="/workspace/huggingface"
export HUGGINGFACE_HUB_CACHE="/workspace/huggingface/hub"

mkdir -p "$HUGGINGFACE_HUB_CACHE"


# Start base services (SSH/Jupyter are usually handled by /start.sh in Runpod images)
# Keep it running in background.
if [[ -x /start.sh ]]; then
  /start.sh &
fi


# Where ComfyUI + venv live (in the IMAGE / container disk)
COMFY_ROOT="/opt/comfyui"
COMFY_REPO="${COMFY_ROOT}/ComfyUI"
VENV="${COMFY_ROOT}/venv"

# Where persistent data lives (NETWORK VOLUME later)
PERSIST="/workspace/comfyui-data"
INPUT="${PERSIST}/input"
OUTPUT="${PERSIST}/output"
#TEMP="${PERSIST}/temp"
WORKFLOWS="${PERSIST}/workflows"
CUSTOM_NODES="${PERSIST}/custom_nodes"
MODELS="${PERSIST}/models"

REPOS_FILE="${PERSIST}/custom_nodes.repos.txt"
PIP_FILE="${PERSIST}/custom_nodes.pip.txt"

DEFAULT_REPOS="/opt/bootstrap/custom_nodes.repos.default.txt"
DEFAULT_PIP="/opt/bootstrap/custom_nodes.pip.default.txt"

mkdir -p "${INPUT}" "${OUTPUT}" "${WORKFLOWS}" "${CUSTOM_NODES}" "${MODELS}"

# Seed defaults (first boot only)
if [[ ! -f "${REPOS_FILE}" ]]; then
  cp "${DEFAULT_REPOS}" "${REPOS_FILE}"
fi
if [[ ! -f "${PIP_FILE}" ]]; then
  cp "${DEFAULT_PIP}" "${PIP_FILE}"
fi

# Wire ComfyUI folders to persistent storage
link_dir () {
  local target="$1"
  local link="$2"

  # If it's already the correct symlink, do nothing.
  if [[ -L "$link" ]] && [[ "$(readlink -f "$link")" == "$(readlink -f "$target")" ]]; then
    return 0
  fi

  # If it exists and is not a symlink, move it aside once (safety).
  if [[ -e "$link" ]] && [[ ! -L "$link" ]]; then
    mv "$link" "${link}.bak.$(date +%s)"
  else
    rm -f "$link"
  fi

  ln -s "$target" "$link"
}

link_dir "${INPUT}" "${COMFY_REPO}/input"
link_dir "${OUTPUT}" "${COMFY_REPO}/output"
#link_dir "${TEMP}" "${COMFY_REPO}/temp"
mkdir -p "${COMFY_REPO}/user/default"
link_dir "${WORKFLOWS}" "${COMFY_REPO}/user/default/workflows"
link_dir "${CUSTOM_NODES}" "${COMFY_REPO}/custom_nodes"



# extra_model_paths.yaml should be editable & persistent, so keep it under /workspace
EXTRA_SRC="${PERSIST}/extra_model_paths.yaml"
EXTRA_DST="${COMFY_REPO}/extra_model_paths.yaml"

# Seed a default config on first boot
if [[ ! -f "${EXTRA_SRC}" ]]; then
  cat > "${EXTRA_SRC}" <<YAML
redirects:
    LLM: |
      models/llm
      models/text_encoders
      models/clip
    llm: |
      models/llm
      models/text_encoders
      models/clip

workspace_models:
  base_path: ${MODELS}
  is_default: true
  checkpoints: checkpoints
  audio_encoders: audio_encoders
  LLM: |
    text_encoders
    llm
    clip
  llm: |
    text_encoders
    llm
    clip
  text_encoders: |
    text_encoders
    llm
    clip
  clip: |
    text_encoders
    llm
    clip
  clip_vision: clip_vision
  controlnet: controlnet
  diffusion_models: diffusion_models
  embeddings: embeddings
  loras: loras
  upscale_models: upscale_models
  latent_upscale_models: latent_upscale_models
  vae: vae
  vae_approx: vae_approx
  ultralytics: ultralytics
  ultralytics_bbox: ultralytics/bbox
  ultralytics_segm: ultralytics/segm
  wildcards: wildcards
  mmaudio: mmaudio
YAML
fi

# Symlink into the ComfyUI repo so ComfyUI uses it
rm -rf "${EXTRA_DST}"
ln -s "${EXTRA_SRC}" "${EXTRA_DST}"



# comfy.settings.json should be editable & persistent, so keep it under /workspace as well
# We don't necessarily want to override with defaults, so just symlink it.
SETTINGS_SRC="${PERSIST}/comfy.settings.json"
SETTINGS_DST="${COMFY_REPO}/user/default/comfy.settings.json"

# Create a valid default settings file on first boot
if [[ ! -f "${SETTINGS_SRC}" ]]; then
  cat > "${SETTINGS_SRC}" <<'JSON'
{}
JSON
fi

link_dir "${SETTINGS_SRC}" "${SETTINGS_DST}" # works for files too



# Helper function for pip check
# Run pip check while allowing RunPod's known NIXL metadata discrepancy.
pip_check () {
  local CHECK_OUTPUT
  local CHECK_STATUS=0
  local UNEXPECTED

  CHECK_OUTPUT="$(python -m pip check 2>&1)" || CHECK_STATUS=$?

  printf '%s\n' "$CHECK_OUTPUT"

  if [[ "${CHECK_STATUS}" -ne 0 ]]; then
    UNEXPECTED="$(printf '%s\n' "$CHECK_OUTPUT" | \
      grep -vF 'nixl 1.5.2 requires nixl-cu12, which is not installed.' || true)"

    if [[ -n "${UNEXPECTED}" ]]; then
      echo "[pip] unexpected dependency errors:" >&2
      printf '%s\n' "$UNEXPECTED" >&2
      return "${CHECK_STATUS}"
    fi

    echo "[pip] ignored known RunPod NIXL CUDA12 metadata discrepancy"
  fi
}




# Activate venv
source "${VENV}/bin/activate"


# Start FileBrowser (persist DB/config under /workspace, but password comes from env each boot)
FILEBROWSER_DIR="/workspace/filebrowser"
FILEBROWSER_DB="${FILEBROWSER_DIR}/filebrowser.db"

mkdir -p "${FILEBROWSER_DIR}"

# Initialize config/db on first boot
if [[ ! -f "${FILEBROWSER_DB}" ]]; then
  filebrowser config init --database "${FILEBROWSER_DB}" || true
fi

# Ensure it serves /workspace as the root
filebrowser config set --database "${FILEBROWSER_DB}" --root /workspace

# Ensure admin user exists + set password each boot from env var
if ! filebrowser users update admin --database "${FILEBROWSER_DB}" --password "${FILEBROWSER_PASSWORD}" 2>/dev/null; then
  filebrowser users add admin "${FILEBROWSER_PASSWORD}" --database "${FILEBROWSER_DB}" --perm.admin
fi


# Start FileBrowser
filebrowser --database "${FILEBROWSER_DB}" -a 0.0.0.0 -p "${FILEBROWSER_PORT}" -r /workspace &




# Start JupyterLab (token = JUPYTER_PASSWORD)
# if [[ -n "${JUPYTER_PASSWORD:-}" ]]; then
#   echo "[jupyter] starting on :${JUPYTER_PORT}"
#   /usr/local/bin/jupyter-lab --ip=0.0.0.0 --port="${JUPYTER_PORT}" --no-browser \
#     --ServerApp.token="${JUPYTER_PASSWORD}" \
#     --ServerApp.password="" \
#     --allow-root \
#     --ServerApp.root_dir=/workspace \
#     --FileContentsManager.delete_to_trash=False \
#     --FileContentsManager.always_delete_dir=True \
#     >/workspace/jupyter.log 2>&1 &
# else
#   echo "[jupyter] JUPYTER_PASSWORD not set; not starting"
# fi







# Sync custom nodes (git clone/update) from repos list
# Format: one git URL per line. Lines starting with # are ignored.
while IFS= read -r line || [[ -n "$line" ]]; do
  line="$(echo "$line" | sed 's/[[:space:]]*$//')"
  [[ -z "${line}" ]] && continue
  [[ "${line}" =~ ^# ]] && continue

  repo="${line}"
  name="$(basename "${repo}" .git)"
  dest="${CUSTOM_NODES}/${name}"

  if [[ -d "${dest}/.git" ]]; then
    if [[ "${UPDATE_CUSTOM_NODES}" == "true" ]]; then
      echo "[custom_nodes] updating ${name}"
      git -C "${dest}" pull --ff-only || echo "[custom_nodes] warning: update failed for ${name}"
    fi
  else
    # If the folder exists but isn't a git repo, remove it and re-clone.
    if [[ -d "${dest}" ]]; then
      echo "[custom_nodes] ${name} exists but is not a git repo; removing and recloning"
      rm -rf "${dest}"
    fi
    
    echo "[custom_nodes] cloning ${name}"
    # timeout 300 git clone --depth 1 "${repo}" "${dest}" || { echo "[custom_nodes] clone timed out/failed for ${repo} (continuing)"; continue; }

    if ! timeout 300 git clone --depth 1 "${repo}" "${dest}"; then
      echo "[custom_nodes] clone failed/timed out for ${repo}; cleaning up"
      rm -rf "${dest}"
      continue
    fi
  fi
done < "${REPOS_FILE}"

# Install your approved pip deps list (optional)
if [[ -s "${PIP_FILE}" ]]; then
  echo "[pip] installing approved deps from ${PIP_FILE}"
  python -m pip install --no-cache-dir -r "${PIP_FILE}"
  # python -m pip check
  pip_check
fi



python - <<'PY'
import torch
import llama_cpp
from llama_cpp import llama_cpp as llama_lib

print("---- PyTorch ----")
print("Version:", torch.__version__)
print("CUDA build:", torch.version.cuda)
print("CUDA available:", torch.cuda.is_available())

if torch.cuda.is_available():
    print("GPU:", torch.cuda.get_device_name(0))

print("\n---- llama.cpp ----")
print("Version:", llama_cpp.__version__)
print("Location:", llama_cpp.__file__)

print("Backend build information:")
print(llama_lib.llama_print_system_info().decode("utf-8", errors="replace"))
PY



# Start ComfyUI
cd "${COMFY_REPO}"
exec python main.py --listen 0.0.0.0 --port "${COMFYUI_PORT}"
