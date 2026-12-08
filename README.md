# setup-servidor

Script em Bash que faz a configuração inicial de um servidor Ubuntu recém-criado (VPS ou nuvem). Ele cria um usuário administrador, reforça o SSH, ativa firewall, fail2ban e atualizações automáticas de segurança, configura swap e, se você pedir, instala Docker ou Nginx com Certbot.

O script pode ser executado mais de uma vez sem efeitos colaterais: cada etapa verifica o estado atual antes de alterar algo.

## Requisitos

- Ubuntu (testado nas versões LTS com systemd). Outros sistemas são recusados.
- Acesso como root ou via `sudo`.
- Uma chave SSH pública já cadastrada no servidor (no root ou no usuário que chamou o `sudo`) ou informada com `--ssh-key`. Sem chave, o script mantém o login por senha para você não perder o acesso.

## Uso rápido

No servidor, como root:

```bash
curl -fsSLO https://raw.githubusercontent.com/cristianmattar/setup-servidor/main/setup-servidor.sh
less setup-servidor.sh
sudo bash setup-servidor.sh --user deploy --docker
```

Leia o script antes de executá-lo. Ele altera a configuração do SSH, do firewall e do sudo.

Ao final, **não feche a sessão atual**. Abra outro terminal e confirme que consegue entrar com o comando que o script mostra, por exemplo:

```bash
ssh -p 22 deploy@IP_DO_SERVIDOR
```

## Opções

### Base (sempre aplicada)

| Opção | Descrição | Padrão |
|---|---|---|
| `--user NOME` | Usuário administrador a criar. | `deploy` |
| `--ssh-key "CHAVE"` | Chave pública SSH do usuário. Se omitida, as chaves do root e de quem chamou o `sudo` são copiadas. | |
| `--ssh-port PORTA` | Porta do SSH. | `22` |
| `--hostname NOME` | Nome do servidor. | não altera |
| `--timezone FUSO` | Fuso horário. | `America/Sao_Paulo` |
| `--swap TAMANHO` | Tamanho do arquivo de swap, por exemplo `2G`. Use `0` para não criar. | `2G` |
| `--allow PORTA` | Libera uma porta adicional no firewall, por exemplo `--allow 8080/tcp`. Pode ser repetida. | |
| `--sudo-password` | Exige senha no sudo. O script pede a senha do usuário. | sudo sem senha |
| `--auto-reboot` | Reinicia às 04:00 quando uma atualização de segurança exigir. | desligado |

### Perfis (opcionais e combináveis)

| Opção | Descrição |
|---|---|
| `--docker` | Instala Docker Engine, Buildx e Compose pelo repositório oficial, limita o tamanho dos logs dos contêineres e adiciona o usuário ao grupo `docker`. |
| `--nginx` | Instala Nginx e Certbot, esconde a versão do Nginx e libera as portas 80 e 443. |

### Exemplos

```bash
# Servidor de aplicação com Docker
sudo bash setup-servidor.sh --user deploy --docker

# Servidor web com Nginx, nome definido e SSH em outra porta
sudo bash setup-servidor.sh --user deploy --nginx --hostname web01 --ssh-port 2222

# Informando a chave SSH diretamente
sudo bash setup-servidor.sh --user deploy --ssh-key "ssh-ed25519 AAAA... voce@maquina"
```

## O que o script faz

1. Atualiza o sistema e instala pacotes básicos (`curl`, `git`, `htop`, `ufw`, `fail2ban`, `unattended-upgrades` e outros).
2. Ajusta o fuso horário e, se informado, o nome do servidor.
3. Cria o usuário administrador, adiciona ao grupo `sudo` e copia as chaves SSH.
4. Reforça o SSH: desativa o login do root e o login por senha (somente se houver chave cadastrada), limita tentativas de autenticação e desativa o X11. Antes de reiniciar o serviço, valida a configuração e desfaz a mudança se ela estiver inválida.
5. Ativa o firewall UFW bloqueando toda entrada, exceto o SSH e as portas que você liberar.
6. Configura o fail2ban para o SSH: 5 tentativas em 10 minutos geram bloqueio de 1 hora.
7. Ativa as atualizações automáticas de segurança.
8. Cria um arquivo de swap com `vm.swappiness=10`, se o servidor ainda não tiver swap.
9. Aplica os perfis pedidos (`--docker`, `--nginx`).
10. Mostra um resumo e os pontos de atenção encontrados.

### Arquivos criados ou alterados

| Arquivo | Conteúdo |
|---|---|
| `/etc/ssh/sshd_config.d/00-seguranca.conf` | Regras de segurança do SSH. |
| `/etc/sudoers.d/90-admin-servidor` | Sudo sem senha para o usuário (não é criado com `--sudo-password`). |
| `/etc/fail2ban/jail.d/sshd.local` | Proteção do SSH no fail2ban. |
| `/etc/apt/apt.conf.d/20auto-upgrades` | Atualizações automáticas. |
| `/etc/apt/apt.conf.d/52unattended-upgrades-reinicio` | Reinício automático (somente com `--auto-reboot`). |
| `/swapfile` e `/etc/sysctl.d/99-swap.conf` | Swap. |
| `/etc/docker/daemon.json` | Limite de logs do Docker (somente se o arquivo ainda não existir). |
| `/etc/nginx/conf.d/00-seguranca.conf` | `server_tokens off` no Nginx. |

## Cuidados

- **Docker ignora o UFW.** Portas publicadas com `ports:` no Docker ficam abertas para a internet mesmo com o firewall ativo. Para serviços internos, como banco de dados, publique em `127.0.0.1` (por exemplo `127.0.0.1:5432:5432`) ou não publique a porta.
- **Sudo sem senha por padrão.** É prático para automação, mas quem tiver a chave SSH do usuário terá acesso total ao servidor. Use `--sudo-password` se preferir exigir senha.
- **Troca de porta do SSH.** Se o seu provedor tiver um firewall externo (security group, firewall da VPS), libere a nova porta lá também antes de executar o script.
- **Certificado HTTPS.** O perfil `--nginx` não emite certificado. Depois de apontar o domínio para o servidor, execute `sudo certbot --nginx -d seu-dominio.com.br`.

## Licença

Distribuído sob a licença MIT. Veja o arquivo [LICENSE](LICENSE).
