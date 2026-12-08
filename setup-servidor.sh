#!/usr/bin/env bash
# Configuração inicial de um servidor Ubuntu recém-criado.
# Base comum (usuário, SSH, firewall, fail2ban, atualizações, swap) e perfis
# opcionais (--docker, --nginx). Pode ser executado mais de uma vez sem efeitos
# colaterais.
set -euo pipefail

USUARIO="deploy"
CHAVE_SSH=""
PORTA_SSH="22"
FUSO="America/Sao_Paulo"
SWAP="2G"
NOME_HOST=""
COM_DOCKER=0
COM_NGINX=0
SUDO_COM_SENHA=0
REINICIO_AUTO=0
PORTAS_EXTRAS=()

ajuda() {
  cat <<'EOF'
Uso: sudo bash setup-servidor.sh [opções]

Base (sempre aplicada):
  --user NOME          Usuário administrador a criar (padrão: deploy).
  --ssh-key "CHAVE"    Chave pública SSH do usuário. Se omitida, as chaves do
                       root (ou de quem chamou o sudo) são copiadas.
  --ssh-port PORTA     Porta do SSH (padrão: 22).
  --hostname NOME      Define o nome do servidor.
  --timezone FUSO      Fuso horário (padrão: America/Sao_Paulo).
  --swap TAMANHO       Tamanho do arquivo de swap, por exemplo 2G. Use 0 para
                       não criar (padrão: 2G).
  --allow PORTA        Libera uma porta adicional no firewall, por exemplo
                       --allow 8080/tcp. Pode ser repetida.
  --sudo-password      Exige senha no sudo. O script pede a senha do usuário.
                       Sem esta opção, o sudo funciona sem senha.
  --auto-reboot        Reinicia automaticamente às 04:00 quando uma atualização
                       de segurança exigir.

Perfis (opcionais, combináveis):
  --docker             Instala Docker Engine, Buildx e Compose.
  --nginx              Instala Nginx e Certbot e libera as portas 80 e 443.

Exemplos:
  sudo bash setup-servidor.sh --user deploy --docker
  sudo bash setup-servidor.sh --user deploy --nginx --hostname web01
EOF
}

etapa() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
aviso() { printf '\033[1;33mAtenção: %s\033[0m\n' "$*"; AVISOS+=("$*"); }
erro() { printf '\033[1;31mErro: %s\033[0m\n' "$*" >&2; exit 1; }
AVISOS=()

exige_valor() { [[ $# -ge 2 && -n "$2" ]] || erro "A opção $1 exige um valor."; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) exige_valor "$@"; USUARIO="$2"; shift 2 ;;
    --ssh-key) exige_valor "$@"; CHAVE_SSH="$2"; shift 2 ;;
    --ssh-port) exige_valor "$@"; PORTA_SSH="$2"; shift 2 ;;
    --hostname) exige_valor "$@"; NOME_HOST="$2"; shift 2 ;;
    --timezone) exige_valor "$@"; FUSO="$2"; shift 2 ;;
    --swap) exige_valor "$@"; SWAP="$2"; shift 2 ;;
    --allow) exige_valor "$@"; PORTAS_EXTRAS+=("$2"); shift 2 ;;
    --sudo-password) SUDO_COM_SENHA=1; shift ;;
    --auto-reboot) REINICIO_AUTO=1; shift ;;
    --docker) COM_DOCKER=1; shift ;;
    --nginx) COM_NGINX=1; shift ;;
    -h|--help) ajuda; exit 0 ;;
    *) erro "A opção $1 não é reconhecida. Execute com --help para ver as opções." ;;
  esac
done

[[ $EUID -eq 0 ]] || erro "Este script precisa ser executado como root (use sudo)."
# shellcheck disable=SC1091
. /etc/os-release
[[ "${ID:-}" == "ubuntu" ]] || erro "Este script foi feito para Ubuntu. Sistema detectado: ${ID:-desconhecido}."
[[ "$USUARIO" =~ ^[a-z_][a-z0-9_-]*$ && "$USUARIO" != "root" ]] ||
  erro "O nome de usuário \"$USUARIO\" é inválido. Use letras minúsculas, números, hífen ou sublinhado, e não use root."
[[ "$PORTA_SSH" =~ ^[0-9]+$ && "$PORTA_SSH" -ge 1 && "$PORTA_SSH" -le 65535 ]] ||
  erro "A porta SSH \"$PORTA_SSH\" é inválida. Informe um número entre 1 e 65535."

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
APT_OPCOES=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# ---------------------------------------------------------------------------
etapa "Atualizando o sistema e instalando pacotes básicos"
apt-get update
apt-get "${APT_OPCOES[@]}" upgrade
apt-get "${APT_OPCOES[@]}" install \
  ca-certificates curl gnupg git htop ufw fail2ban python3-systemd unattended-upgrades

# ---------------------------------------------------------------------------
etapa "Ajustando fuso horário e nome do servidor"
timedatectl set-timezone "$FUSO"
if [[ -n "$NOME_HOST" ]]; then
  hostnamectl set-hostname "$NOME_HOST"
  grep -q "127.0.1.1[[:space:]]\+$NOME_HOST" /etc/hosts || echo "127.0.1.1 $NOME_HOST" >> /etc/hosts
fi

# ---------------------------------------------------------------------------
etapa "Criando o usuário administrador \"$USUARIO\""
if ! id "$USUARIO" &>/dev/null; then
  adduser --disabled-password --gecos "" "$USUARIO"
fi
usermod -aG sudo "$USUARIO"

CASA="$(getent passwd "$USUARIO" | cut -d: -f6)"
ARQ_CHAVES="$CASA/.ssh/authorized_keys"
install -d -m 700 -o "$USUARIO" -g "$USUARIO" "$CASA/.ssh"
touch "$ARQ_CHAVES"

adicionar_chave() {
  grep -qxF "$1" "$ARQ_CHAVES" || echo "$1" >> "$ARQ_CHAVES"
}

if [[ -n "$CHAVE_SSH" ]]; then
  adicionar_chave "$CHAVE_SSH"
else
  ORIGENS=(/root/.ssh/authorized_keys)
  if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
    ORIGENS+=("$(getent passwd "$SUDO_USER" | cut -d: -f6)/.ssh/authorized_keys")
  fi
  for origem in "${ORIGENS[@]}"; do
    [[ -f "$origem" ]] || continue
    while IFS= read -r linha; do
      # Somente linhas que começam pelo tipo da chave. Linhas com opções
      # (como o bloqueio de root usado por alguns provedores) são ignoradas.
      if [[ "$linha" =~ ^(ssh-|ecdsa-|sk-) ]]; then
        adicionar_chave "$linha"
      fi
    done < "$origem"
  done
fi
chown "$USUARIO:$USUARIO" "$ARQ_CHAVES"
chmod 600 "$ARQ_CHAVES"

ARQ_SUDO="/etc/sudoers.d/90-admin-servidor"
if [[ $SUDO_COM_SENHA -eq 1 ]]; then
  rm -f "$ARQ_SUDO"
  if passwd -S "$USUARIO" | awk '{exit !($2 == "L" || $2 == "NP")}'; then
    [[ -t 0 ]] || erro "A opção --sudo-password exige um terminal interativo para definir a senha de \"$USUARIO\"."
    echo "Defina a senha de \"$USUARIO\". Ela será pedida a cada uso do sudo."
    passwd "$USUARIO"
  fi
else
  echo "$USUARIO ALL=(ALL) NOPASSWD:ALL" > "$ARQ_SUDO"
  chmod 440 "$ARQ_SUDO"
  visudo -cf "$ARQ_SUDO" >/dev/null || { rm -f "$ARQ_SUDO"; erro "A regra de sudo gerada é inválida e foi removida."; }
fi

# ---------------------------------------------------------------------------
etapa "Reforçando a configuração do SSH"
grep -qE '^Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config ||
  sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config

# O prefixo 00 garante prioridade sobre o 50-cloud-init.conf, que em alguns
# provedores reativa o login por senha. No sshd, vale a primeira ocorrência.
ARQ_SSH="/etc/ssh/sshd_config.d/00-seguranca.conf"
{
  echo "# Gerado por setup-servidor.sh"
  echo "Port $PORTA_SSH"
  echo "PubkeyAuthentication yes"
  echo "MaxAuthTries 3"
  echo "X11Forwarding no"
  if [[ -s "$ARQ_CHAVES" ]]; then
    echo "PermitRootLogin no"
    echo "PasswordAuthentication no"
    echo "KbdInteractiveAuthentication no"
  fi
} > "$ARQ_SSH"
chmod 644 "$ARQ_SSH"

if [[ ! -s "$ARQ_CHAVES" ]]; then
  aviso "Nenhuma chave SSH foi encontrada para \"$USUARIO\". Para evitar a perda de acesso, o login por senha e o login do root foram mantidos. Execute o script novamente com --ssh-key \"sua chave pública\"."
fi

mkdir -p /run/sshd
sshd -t || { rm -f "$ARQ_SSH"; erro "A configuração do SSH ficou inválida e foi desfeita. Nada foi alterado no serviço."; }

systemctl daemon-reload
if systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
  # Ubuntu com ativação por socket: a porta é lida pelo ssh.socket.
  # Parar o serviço não derruba as sessões já abertas.
  systemctl stop ssh.service || true
  systemctl restart ssh.socket
else
  systemctl restart ssh
fi

sleep 1
if ! ss -H -tln "sport = :$PORTA_SSH" | grep -q .; then
  erro "O SSH não está escutando na porta $PORTA_SSH. O firewall não foi ativado. Não feche esta sessão e verifique com: systemctl status ssh ssh.socket"
fi
if [[ -s "$ARQ_CHAVES" ]] && sshd -T 2>/dev/null | grep -qi '^passwordauthentication yes'; then
  aviso "O login por senha continua ativo, porque outro arquivo em /etc/ssh/sshd_config.d tem prioridade. Verifique com: sshd -T | grep -i passwordauthentication"
fi

# ---------------------------------------------------------------------------
etapa "Configurando o firewall (UFW)"
ufw default deny incoming
ufw default allow outgoing
ufw allow "$PORTA_SSH/tcp" comment "SSH"
for porta in "${PORTAS_EXTRAS[@]}"; do
  ufw allow "$porta"
done
if [[ $COM_NGINX -eq 1 ]]; then
  ufw allow 80/tcp comment "HTTP"
  ufw allow 443/tcp comment "HTTPS"
fi
ufw --force enable

# ---------------------------------------------------------------------------
etapa "Configurando o fail2ban para o SSH"
cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
port = $PORTA_SSH
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl enable fail2ban
systemctl restart fail2ban

# ---------------------------------------------------------------------------
etapa "Ativando as atualizações automáticas de segurança"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
ARQ_REINICIO="/etc/apt/apt.conf.d/52unattended-upgrades-reinicio"
if [[ $REINICIO_AUTO -eq 1 ]]; then
  cat > "$ARQ_REINICIO" <<'EOF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
EOF
else
  rm -f "$ARQ_REINICIO"
fi

# ---------------------------------------------------------------------------
if [[ "$SWAP" != "0" ]]; then
  etapa "Configurando o swap"
  if [[ -n "$(swapon --show --noheadings)" ]]; then
    echo "O servidor já possui swap ativo. Nenhuma alteração foi feita."
  elif [[ -e /swapfile ]]; then
    aviso "O arquivo /swapfile já existe, mas não está ativo. O swap não foi alterado."
  else
    fallocate -l "$SWAP" /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    echo 'vm.swappiness=10' > /etc/sysctl.d/99-swap.conf
    sysctl -q -p /etc/sysctl.d/99-swap.conf
  fi
fi

# ---------------------------------------------------------------------------
if [[ $COM_DOCKER -eq 1 ]]; then
  etapa "Instalando o Docker Engine, o Buildx e o Compose"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${UBUNTU_CODENAME:-$VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update
  apt-get "${APT_OPCOES[@]}" install \
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

  if [[ ! -e /etc/docker/daemon.json ]]; then
    # Limita o tamanho dos logs dos contêineres para não encher o disco.
    cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
EOF
    systemctl restart docker
  fi
  systemctl enable --now docker
  usermod -aG docker "$USUARIO"
  aviso "O Docker publica portas diretamente no iptables e ignora o UFW. Toda porta publicada com \"ports:\" fica aberta para a internet. Para serviços internos (banco de dados, painéis), publique em 127.0.0.1, por exemplo \"127.0.0.1:5432:5432\", ou não publique a porta."
fi

# ---------------------------------------------------------------------------
if [[ $COM_NGINX -eq 1 ]]; then
  etapa "Instalando o Nginx e o Certbot"
  apt-get "${APT_OPCOES[@]}" install nginx certbot python3-certbot-nginx
  echo 'server_tokens off;' > /etc/nginx/conf.d/00-seguranca.conf
  nginx -t
  systemctl enable --now nginx
  systemctl reload nginx
fi

# ---------------------------------------------------------------------------
etapa "Configuração concluída"
IP="$(hostname -I | awk '{print $1}')"
echo "Usuário administrador: $USUARIO"
echo "Porta do SSH: $PORTA_SSH"
echo "Firewall:"
ufw status | sed 's/^/  /'
[[ $COM_NGINX -eq 1 ]] && echo "Para emitir o certificado HTTPS: sudo certbot --nginx -d seu-dominio.com.br"
[[ -f /var/run/reboot-required ]] && aviso "As atualizações instaladas exigem reinicialização. Execute \"sudo reboot\" depois de validar o acesso."

if [[ ${#AVISOS[@]} -gt 0 ]]; then
  printf '\n\033[1;33mPontos de atenção:\033[0m\n'
  for a in "${AVISOS[@]}"; do
    echo "  - $a"
  done
fi

printf '\n\033[1;32mAntes de fechar esta sessão, abra outro terminal e confirme o acesso:\033[0m\n'
echo "  ssh -p $PORTA_SSH $USUARIO@$IP"
