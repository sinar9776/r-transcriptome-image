#!/bin/bash
#SBATCH --job-name=rstudio46
#SBATCH --time=12:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --partition=short
#SBATCH --mem=64G
#SBATCH --output=rstudio_%j.out
#SBATCH --error=rstudio_%j.err

## ============================
## User-defined paths and settings
## ============================
SINGULARITY_IMAGE="/hpcnfs/home/ieo7395/image/r_transcriptome_2.0_r4.6.2.sif"
LOGIN_HOST="login.ieo.it"
LOCAL_PORT=8787               # port on your Mac for the browser

USER=$(whoami)
R_VERSION=4.6.2
HOME_DIR="/hpcnfs/data/BA/sinaR/rstudio_server/${R_VERSION}/home/${USER}"
R_LIBS_USER="${HOME_DIR}/R_libs_${R_VERSION}"
mkdir -p "${HOME_DIR}" "${R_LIBS_USER}"

if [ ! -f "${SINGULARITY_IMAGE}" ]; then
  echo "ERROR: image not found: ${SINGULARITY_IMAGE}" >&2
  exit 1
fi

## ============================
## Unique free port: personal port from your UID, fallback to a random free one
## ============================
PORT=$(python3 - <<'PY'
import os, random, socket
uid = os.getuid()
candidates = [20000 + (uid % 20000)] + random.sample(range(20000, 60000), 500)
for p in candidates:
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        s.bind(("", p))
        s.close()
        print(p)
        break
    except OSError:
        s.close()
PY
)
if [ -z "${PORT}" ]; then
  echo "ERROR: could not find a free port" >&2
  exit 1
fi

## ============================
## RStudio Server runtime dirs (per job, deleted at the end)
## ============================
WORKDIR=$(mktemp -d -p /tmp "rstudio_${SLURM_JOB_ID}_XXXX")
trap 'rm -rf "${WORKDIR}"' EXIT
mkdir -p -m 700 "${WORKDIR}/run" "${WORKDIR}/tmp" "${WORKDIR}/var/lib/rstudio-server"

cat > "${WORKDIR}/database.conf" <<END
provider=sqlite
directory=/var/lib/rstudio-server
END

# Every R session uses your 4.6 library and the job's CPUs
cat > "${WORKDIR}/rsession.sh" <<END
#!/bin/sh
export R_LIBS_USER=${R_LIBS_USER}
export OMP_NUM_THREADS=${SLURM_CPUS_PER_TASK}
exec /usr/lib/rstudio-server/bin/rsession "\${@}"
END
chmod +x "${WORKDIR}/rsession.sh"

## ============================
## Authentication
## ============================
PASSWORD=$(openssl rand -base64 15)
export SINGULARITYENV_USER=${USER}
export SINGULARITYENV_PASSWORD=${PASSWORD}
export SINGULARITYENV_R_LIBS_USER=${R_LIBS_USER}
export SINGULARITYENV_RSTUDIO_SESSION_TIMEOUT=0

## ============================
## Only use options this RStudio Server version supports
## ============================
RSERVER_HELP=$(singularity exec --cleanenv "${SINGULARITY_IMAGE}" \
  /usr/lib/rstudio-server/bin/rserver --help 2>&1)
EXTRA_OPTS=()
grep -q -- "--auth-timeout-minutes" <<< "${RSERVER_HELP}" && EXTRA_OPTS+=(--auth-timeout-minutes=0)

NODE=$(hostname -s)

cat <<END

==========================================================
RStudio Server (R ${R_VERSION}) running on ${NODE}:${PORT}
Job ID: ${SLURM_JOB_ID}

1. On your Mac, open a NEW Terminal and run:
   ssh -N -L ${LOCAL_PORT}:localhost:${PORT} -J ${USER}@${LOGIN_HOST} ${USER}@${NODE}
   (it will look like it hangs - that's correct, leave it open)

2. In your browser open:
   http://localhost:${LOCAL_PORT}

3. Log in with:
   user:     ${USER}
   password: ${PASSWORD}

When finished: File > Quit Session in RStudio, then on the HPC:
   scancel ${SLURM_JOB_ID}
==========================================================
END

## ============================
## Launch
## ============================
singularity exec --cleanenv \
  --home "${HOME_DIR}" \
  --bind "${WORKDIR}/run:/run,${WORKDIR}/tmp:/tmp,${WORKDIR}/var/lib/rstudio-server:/var/lib/rstudio-server" \
  --bind "${WORKDIR}/database.conf:/etc/rstudio/database.conf,${WORKDIR}/rsession.sh:/etc/rstudio/rsession.sh" \
  --bind /hpcnfs:/hpcnfs \
  "${SINGULARITY_IMAGE}" \
  /usr/lib/rstudio-server/bin/rserver \
    --www-port="${PORT}" \
    --server-user="${USER}" \
    --auth-none=0 \
    --auth-pam-helper-path=pam-helper \
    --rsession-path=/etc/rstudio/rsession.sh \
    "${EXTRA_OPTS[@]}"

    
