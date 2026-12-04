FROM runpod/pytorch:2.2.0-cu1320-torch2150-ubuntu2404

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1

# ---- System deps your nodes require ----
RUN apt-get update --yes && \
    apt-get install --yes --no-install-recommends \
      git curl wget ca-certificates tar \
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
ARG COMFYUI_COMMIT=a277b5bf213e8a44fa34817b7770b54f86ef4cea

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


# ---- Install your pinned llama-cpp wheel into the venv ----
ARG LLAMA_WHEEL_URL="https://github.com/JamePeng/llama-cpp-python/releases/download/v0.4.9-cu132-linux-20261130/llama_cpp_python-0.4.9+cu132-cp312-cp312-linux_x86_64.whl"
RUN ${COMFY_ROOT}/venv/bin/python -m pip install --no-cache-dir "${LLAMA_WHEEL_URL}"

# ---- Bootstrap defaults (copied into /workspace on first boot) ----
RUN mkdir -p /opt/bootstrap
COPY custom_nodes.repos.default.txt /opt/bootstrap/custom_nodes.repos.default.txt
COPY custom_nodes.pip.default.txt /opt/bootstrap/custom_nodes.pip.default.txt

# ---- Startup script ----
COPY start.sh /opt/bootstrap/start.sh
RUN chmod +x /opt/bootstrap/start.sh

EXPOSE 8188 8888 8080

CMD ["/opt/bootstrap/start.sh"]
