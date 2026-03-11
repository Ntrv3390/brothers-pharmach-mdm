# Brother Pharmach MDM - Windows Server Setup Guide (Step by Step)

This guide is written for a fresh client Windows machine and focuses on a stable Docker-based setup.
It is practical, simple, and includes fixes for the most common errors.

---

## 1) What this setup gives you

After finishing this guide, you will have:

- PostgreSQL database running in Docker
- Brother Pharmach MDM server running in Docker
- Auto database initialization on first clean deployment
- Working web panel on port 8080
- Working MQTT service on port 31000
- Public domain available at https://brothers-mdm.com through Cloudflare Tunnel

---

## 2) Minimum system requirements

Use a machine with at least:

- 4 CPU cores
- 8 GB RAM (16 GB recommended)
- 30 GB free disk space
- Stable internet connection

Software required:

- Git for Windows
- Docker Desktop (with WSL2 backend enabled)
- WSL2 with Ubuntu installed
- (Optional) Android build tools only if you want to build APK on this server

---

## 3) Install required software

### 3.1 Install Git for Windows

Download and install Git from the official site.

### 3.2 Install WSL2 and Ubuntu

Open PowerShell as Administrator and run:

    wsl --install

Restart if prompted.

Check WSL status:

    wsl -l -v

You should see Ubuntu with Version 2.

### 3.3 Install Docker Desktop

Install Docker Desktop and make sure:

- Use WSL2 based engine is enabled
- Ubuntu integration is enabled in Docker Desktop settings

Check Docker from PowerShell:

    docker version

If Server section is missing, Docker Desktop is not fully started yet.

---

## 4) Get the project code

Open PowerShell and run:

    cd C:\programming
    git clone <your-repo-url> brother-pharmach-mdm
    cd brother-pharmach-mdm

If project is already present, pull latest:

    git pull

---

## 5) Configure environment

Go to server folder:

    cd hmdm-server

If .env file does not exist, create it from template (if template exists), or create manually.

Recommended minimum values:

- DB_NAME=hmdm
- DB_USER=hmdm
- DB_PASSWORD=strong_password_here
- BASE_URL=https://brothers-mdm.com
- HASH_SECRET=long_random_secret
- JWT_SECRET=long_random_secret
- CLOUDFLARED_CONFIG_DIR=./cloudflared

Important:

- BASE_URL should stay as https://brothers-mdm.com for production.
- CLOUDFLARED_CONFIG_DIR must contain config.yml and tunnel credentials JSON.
- Do not keep default secrets in production.

### 5.1 Prepare Cloudflare Tunnel files (no token flow)

Run these commands inside WSL Ubuntu:

    cloudflared login
    cloudflared tunnel create brothers-mdm
    cloudflared tunnel route dns brothers-mdm brothers-mdm.com

Then create this file on host:

    C:\programming\brother-pharmach-mdm\hmdm-server\cloudflared\config.yml

Use this content (replace UUID):

    tunnel: YOUR_TUNNEL_UUID
    credentials-file: /etc/cloudflared/YOUR_TUNNEL_UUID.json
    ingress:
      - hostname: brothers-mdm.com
        service: http://hmdm:8080
      - service: http_status:404

Copy the generated credentials JSON from WSL cloudflared path into:

    C:\programming\brother-pharmach-mdm\hmdm-server\cloudflared\YOUR_TUNNEL_UUID.json

---

## 6) First deployment (simple and recommended)

Go to project root:

    cd C:\programming\brother-pharmach-mdm

Run the one-command Docker deployment script from WSL:

    wsl bash -lc "cd /mnt/c/programming/brother-pharmach-mdm && ./build_and_deploy_all_docker.sh"

What this does:

1. Builds Docker images
2. Starts postgres, hmdm, and cloudflared containers
3. Waits for health checks
4. Finishes with service status

---

## 7) Verify everything is running

From PowerShell:

    cd C:\programming\brother-pharmach-mdm\hmdm-server
    docker compose ps

Expected:

- hmdm-postgres status healthy
- hmdm-server status healthy
- hmdm-cloudflared status running

Check server logs:

    docker logs hmdm-server --tail 100

Open browser:

- https://brothers-mdm.com

---

## 8) Optional operations

### 8.1 Force fresh database (danger: deletes existing DB data)

    wsl bash -lc "cd /mnt/c/programming/brother-pharmach-mdm && FORCE_RECREATE_VOLUMES=1 ./build_and_deploy_all_docker.sh"

### 8.2 Build and deploy Android APK + DB metadata update

    wsl bash -lc "cd /mnt/c/programming/brother-pharmach-mdm && RUN_ANDROID_APK_DEPLOY=1 DB_PASSWORD=your_db_password ./build_and_deploy_all_docker.sh"

### 8.3 Seed demo SQL data

    wsl bash -lc "cd /mnt/c/programming/brother-pharmach-mdm && RUN_DEMO_SQL=1 DEMO_SQL_FILE=insert_demo_data_h0001.sql ./build_and_deploy_all_docker.sh"

---

## 9) Daily operations

Start services:

    cd C:\programming\brother-pharmach-mdm\hmdm-server
    docker compose up -d

Stop services:

    docker compose down

Restart services:

    docker compose restart

Rebuild after code/config change:

    docker compose up -d --build

---

## 10) Common issues and exact fixes

### Issue A: Docker daemon pipe error

Error example:

- open //./pipe/dockerDesktopLinuxEngine: The system cannot find the file specified

Fix:

1. Start Docker Desktop
2. Wait until engine is ready
3. Re-run command

### Issue B: Container name already in use

Error example:

- container name "/hmdm-server" is already in use

Fix:

    docker rm -f hmdm-server
    cd C:\programming\brother-pharmach-mdm\hmdm-server
    docker compose up -d

### Issue C: DB init SQL duplicate key error on reused database

Cause:

- Old postgres volume already contains seeded data

Fix:

- Current entrypoint is idempotent and skips seed SQL when DB already initialized
- For fully clean setup, recreate volumes:

    wsl bash -lc "cd /mnt/c/programming/brother-pharmach-mdm && FORCE_RECREATE_VOLUMES=1 ./build_and_deploy_all_docker.sh"

### Issue D: Port already in use (8080 or 31000)

Fix:

1. Change HTTP_PORT or MQTT_PORT in hmdm-server/.env
2. Restart:

    cd C:\programming\brother-pharmach-mdm\hmdm-server
    docker compose up -d

### Issue E: Cloudflare tunnel keeps restarting

Cause:

- Missing/invalid cloudflared config.yml or credentials JSON

Fix:

1. Check required files exist:

    C:\programming\brother-pharmach-mdm\hmdm-server\cloudflared\config.yml
    C:\programming\brother-pharmach-mdm\hmdm-server\cloudflared\YOUR_TUNNEL_UUID.json

2. Restart stack:

    cd C:\programming\brother-pharmach-mdm\hmdm-server
    docker compose up -d

3. Check logs:

    docker logs hmdm-cloudflared --tail 100

---

## 11) Production safety checklist

Before handing over to client users, confirm:

- Strong DB_PASSWORD, HASH_SECRET, JWT_SECRET are set
- BASE_URL is set to https://brothers-mdm.com
- cloudflared config.yml and credentials JSON are present and tunnel container is running
- Firewall allows inbound 8080 and 31000 (or your custom ports)
- docker compose ps shows both services healthy
- You can open web panel from another machine using https://brothers-mdm.com
- Backups are configured for postgres_data Docker volume

---

## 12) Backup and restore basics

### Backup PostgreSQL volume (logical backup)

    docker exec -e PGPASSWORD=hmdm hmdm-postgres pg_dump -U hmdm -d hmdm > hmdm_backup.sql

### Restore PostgreSQL dump

    docker exec -i -e PGPASSWORD=hmdm hmdm-postgres psql -U hmdm -d hmdm < hmdm_backup.sql

Replace credentials with your real values.

---

If you follow this file in order, setup should complete cleanly and repeatably on client Windows environments.
