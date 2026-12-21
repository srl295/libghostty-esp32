FROM nixos/nix:latest AS builder

# Update Nix channels and enable experimental features for flakes
RUN nix-channel --update
RUN echo "experimental-features = nix-command flakes" >> /etc/nix/nix.conf

# Set the working directory for the application
WORKDIR /app

# Copy necessary files for the Nix Flake
COPY flake.nix flake.lock  ./

# Cache dependencies using Nix
RUN nix develop .

# Copy the entire application source code
COPY . .

# Build the application using the Nix Flake
CMD nix develop --command bash -c "cmake -S . -B build &&  cmake --build build -j$(nproc)"
