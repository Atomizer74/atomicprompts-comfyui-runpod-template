FROM runpod/pytorch:2.2.0-cu1320-torch2150-ubuntu2404

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1

# ---- System deps your nodes require ----
RUN apt-get update --yes && \
    apt-get install --yes --no-install-recommends \
      coreutils git curl wget ca-certificates tar \
      ffmpeg \
      libegl1 libegl-mesa0 \
    && rm -rf /var/lib/apt/lists/*

RUN rm -rf /root/.cache/pip || true


# ---- Install Filebrowser ----
ARG FILEBROWSER_VERSION=v2.63.23
ARG FILEBROWSER_TARBALL_URL="https://github.com/filebrowser/filebrowser/releases/download/${FILEBROWSER_VERSION}/linux-amd64-filebrowser.tar.gz"

RUN curl -L --fail "${FILEBROWSER_TARBALL_URL}" -o /tmp/filebrowser.tar.gz && \
    tar -xzf /tmp/filebrowser.tar.gz -C /tmp && \
    install -m 0755 /tmp/filebrowser /usr/local/bin/filebrowser && \
    rm -rf /tmp/filebrowser /tmp/filebrowser.tar.gz


# ---- Install ComfyUI into /opt (NOT /workspace) ----
ENV COMFY_ROOT=/opt/comfyui
RUN mkdir -p ${COMFY_ROOT}

# Pin ComfyUI commit
# ComfyUI v0.49.0 commit: 81ede5430d11d1b4020e8bf0d84fbf990896696e
# ComfyUI v0.48.0 commit: 96489a738aa2b10cf8505d63348543d5d9e0595a
ARG COMFYUI_COMMIT=81ede5430d11d1b4020e8bf0d84fbf990896696e

RUN git clone --depth 1 https://github.com/comfyanonymous/ComfyUI.git ${COMFY_ROOT}/ComfyUI && \
    cd ${COMFY_ROOT}/ComfyUI && \
    git fetch --depth 1 origin ${COMFYUI_COMMIT} && \
    git checkout ${COMFYUI_COMMIT}

# ---- Create venv and install python deps ----
RUN python3 -m venv ${COMFY_ROOT}/venv
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir --upgrade pip wheel setuptools

# ComfyUI requirements
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir -r ${COMFY_ROOT}/ComfyUI/requirements.txt

# ---- Install the Huggingface CLI ----
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir "huggingface_hub[cli]"


# Small utilities / commonly-used pure-python deps
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir \
    colorama json_repair protobuf piexif dill gitpython joblib pilgram pywavelets

# Priority nodes you listed (nvidia-vfx, outputlists, videohelpersuite, easy-use)
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir \
    "nvidia-vfx>=0.2" \
    nums-from-string fastnumbers jsonpath_ng pandas odfpy openpyxl xlrd pyxlsb chardet skia-python pyexiftool deepdiff \
    opencv-python imageio imageio-ffmpeg \
    accelerate "clip_interrogator>=0.6.0" onnxruntime opencv-python-headless matplotlib peft \
    "huggingface_hub>=0.25.2" cmake "gguf>=0.13.0"

# Bigger / more fragile deps (optional)
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir \
    "transformers[timm]>=4.50.0" "timm>=1.0.8" \
    "ultralytics>=8.3.162" "ninja~=1.11.1.4" \
    scikit-image scikit-learn \
    rembg pymupdf segment-anything docling doclayout-yolo


# Git installs (more likely to break; isolate them)
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir \
    "git+https://github.com/facebookresearch/sam2" \
    "git+https://github.com/ltdrdata/img2texture.git" \
    "git+https://github.com/ltdrdata/cstr" \
    "git+https://github.com/ltdrdata/ffmpy.git"

# MMAudio / LTXVideo
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir \
    torchdiffeq \
    librosa \
    omegaconf \
    "open_clip_torch>=2.29.0" \
    "ftfy>=6.1.1" \
    "colour-science>=0.4.4" \
    kornia \
    openimageio




# ---- Install your pinned llama-cpp wheel into the venv ----
# ARG LLAMA_WHEEL_URL="https://github.com/JamePeng/llama-cpp-python/releases/download/v0.4.10-cu132-linux-20261205/llama_cpp_python-0.4.10+cu132-cp312-cp312-linux_x86_64.whl"
ARG LLAMA_WHEEL_URL="https://github.com/JamePeng/llama-cpp-python/releases/download/v0.4.11-cu132-linux-20261219/llama_cpp_python-0.4.11+cu132-cp312-cp312-linux_x86_64.whl"
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --upgrade --no-cache-dir "${LLAMA_WHEEL_URL}"

# Last failure: 0.610 rembg 2.0.94 has requirement numpy<3.0.0,>=2.5.5, but you have numpy 2.3.2.
# So upgrading to ensure 2.5.5 or higher, dumb that rembg didn't just install it when installed above.
# Looks like the llama cpp wheel specifically installs 2.3.2, let's try this after that and see if it still has issues
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir "numpy>=2.5.5"


# Final PIP check
RUN ${COMFY_ROOT}/venv/bin/python -m pip check


# ---- Bootstrap defaults (copied into /workspace on first boot) ----
RUN mkdir -p /opt/bootstrap
COPY custom_nodes.repos.default.txt /opt/bootstrap/custom_nodes.repos.default.txt
COPY custom_nodes.pip.default.txt /opt/bootstrap/custom_nodes.pip.default.txt

# ---- Startup script ----
COPY start.sh /opt/bootstrap/start.sh
RUN chmod +x /opt/bootstrap/start.sh

EXPOSE 8188 8888 8080

CMD ["/opt/bootstrap/start.sh"]
