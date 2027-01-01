FROM debian:trixie
ARG RPI_IMAGE_GEN=42aff1e
RUN apt-get update && apt-get install -y --no-install-recommends \
      git ca-certificates sudo debhelper dpkg-dev fdisk e2fsprogs mtools qemu-user-static
RUN git clone https://github.com/raspberrypi/rpi-image-gen /opt/rpi-image-gen \
    && git -C /opt/rpi-image-gen checkout -q "$RPI_IMAGE_GEN" \
    && cd /opt/rpi-image-gen && ./install_deps.sh
RUN useradd -m -u 1000 builder && usermod --add-subuids 100000-165535 --add-subgids 100000-165535 builder
