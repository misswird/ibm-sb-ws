#!/bin/bash
# ibmf install.sh — IBM 免费机 sing-box 节点一键部署（交互向导）
# 基于 byJoey/ibmfree，核心脚本来自 eooce (github.com/eooce)。
# v1.1 修订（2026-12-08）：删除结尾的 iptables -F；核心脚本下载后做 SHA256 校验；
# 以 printf -v 取代 eval；密钥不再明文回显；超时 60s → 300s；合并重复的推荐安装流程。
set -uo pipefail
# --- Color Definitions ---
COLOR_RED='\033[0;31m'
COLOR_GREEN='\033[0;32m'
COLOR_YELLOW='\033[0;33m'
COLOR_BLUE='\033[0;34m' 
COLOR_MAGENTA='\033[0;35m'
COLOR_CYAN='\033[0;36m'
COLOR_WHITE_BOLD='\033[1;37m' 
COLOR_RESET='\033[0m' # No Color

# --- Helper Functions ---
print_separator() {
  echo -e "${COLOR_BLUE}======================================================================${COLOR_RESET}"
}

print_header() {
  local header_text="$1"
  local color_code="$2"
  if [ -z "$color_code" ]; then
    color_code="${COLOR_WHITE_BOLD}" # Default header color
  fi
  print_separator
  echo -e "${color_code}${header_text}${COLOR_RESET}"
  print_separator
}

# --- Welcome Message ---
print_header "欢迎使用 IBM-sb-ws 增强配置脚本" "${COLOR_GREEN}" 
echo -e "${COLOR_GREEN}  此脚本由 ${COLOR_WHITE_BOLD}Joey (joeyblog.net)${COLOR_GREEN} 维护和增强。${COLOR_RESET}"
echo -e "${COLOR_GREEN}  核心功能由 ${COLOR_WHITE_BOLD}老王 (github.com/eooce)${COLOR_GREEN} 实现。${COLOR_RESET}"
echo
echo -e "${COLOR_GREEN}  如果您对 ${COLOR_WHITE_BOLD}此增强脚本${COLOR_GREEN} 有任何反馈，请通过 Telegram 联系 Joey:${COLOR_RESET}"
echo -e "${COLOR_GREEN}    Joey's Feedback TG: ${COLOR_WHITE_BOLD}https://t.me/+ft-zI76oovgwNmRh${COLOR_RESET}"
print_separator
echo -e "${COLOR_GREEN}>>> 小白用户建议直接一路回车，使用默认配置快速完成部署 <<<${COLOR_RESET}" 
echo

# --- 读取用户输入的函数 ---
# 用法：read_input "提示文字" 变量名 "默认值" "建议文字" ["secret"]
# 第 5 个参数为 secret 时，默认值在提示中显示为 [已设置]，不回显原文。
# 注意：赋值一律用 printf -v，不用 eval，避免输入中的引号或 $() 被执行。
read_input() {
  local prompt_text="$1"
  local variable_name="$2"
  local default_value="$3"
  local advice_text="${4:-}"
  local secret_flag="${5:-}"

  if [ -n "$advice_text" ]; then
    echo -e "${COLOR_CYAN}  ${advice_text}${COLOR_RESET}"
  fi

  local display_default="$default_value"
  if [ -n "$secret_flag" ] && [ -n "$display_default" ]; then
    display_default="[已设置]"
  fi

  if [ -n "$default_value" ]; then
    read -p "$(echo -e ${COLOR_YELLOW}"[?] ${prompt_text} [${display_default}]: "${COLOR_RESET})" user_input
    printf -v "$variable_name" '%s' "${user_input:-$default_value}"
  else
    local current_var_value="${!variable_name:-}"
    local display_current="$current_var_value"
    if [ -n "$secret_flag" ] && [ -n "$display_current" ]; then
      display_current="[已设置]"
    fi
    if [ -n "$current_var_value" ]; then
        read -p "$(echo -e ${COLOR_YELLOW}"[?] ${prompt_text} [${display_current}]: "${COLOR_RESET})" user_input
        printf -v "$variable_name" '%s' "${user_input:-$current_var_value}"
    else
        read -p "$(echo -e ${COLOR_YELLOW}"[?] ${prompt_text}: "${COLOR_RESET})" user_input
        printf -v "$variable_name" '%s' "$user_input"
    fi
  fi
  echo
}

# --- 输入校验与密钥打码 ---
is_valid_uuid() {
  [[ "$1" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}

is_valid_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

# 密钥只显示首尾各 4 位，中间打码；太短则全部打码；为空显示未设置
mask_secret() {
  local value="$1"
  if [ -z "$value" ]; then echo "(未设置)"; return; fi
  if [ "${#value}" -le 8 ]; then echo "********"; else echo "${value:0:4}********${value: -4}"; fi
}

# 端口输入：只接受 1-65535，非法值清空并提示，不会把非法端口带进部署
read_port_input() {
  local prompt_text="$1" variable_name="$2" default_value="$3"
  read_input "$prompt_text" "$variable_name" "$default_value"
  local value="${!variable_name:-}"
  if [ -n "$value" ] && ! is_valid_port "$value"; then
    echo -e "${COLOR_YELLOW}  ⚠ 端口 \"$value\" 无效（应为 1-65535），已忽略该项。${COLOR_RESET}"
    printf -v "$variable_name" '%s' ""
  fi
}

# --- 初始化变量 ---
CUSTOM_UUID=""
NEZHA_SERVER="" 
NEZHA_PORT=""   
NEZHA_KEY=""    
ARGO_DOMAIN=""  
ARGO_AUTH=""    
NAME="ibm" 
CFIP="cloudflare.182682.xyz" 
CFPORT="443" 
CHAT_ID=""      
BOT_TOKEN=""    
UPLOAD_URL=""   
declare -a PREFERRED_ADD_LIST=()
CURRENT_INSTALL_MODE="recommended" 

FILE_PATH='./temp'      
ARGO_PORT=''        
TUIC_PORT=''       
HY2_PORT=''        
REALITY_PORT=''    


# --- 核心脚本来源与完整性校验 ---
# SB_SCRIPT_URL 为核心脚本下载地址；SB_SCRIPT_SHA256 为该文件当前版本的 SHA256，
# 下载后校验，不一致则删除文件并拒绝执行。上游更新文件后，需同步更新此值。
# 可用环境变量覆盖：SB_SCRIPT_URL / SB_SCRIPT_SHA256 / SB_TIMEOUT_SECONDS。
SB_SCRIPT_URL="${SB_SCRIPT_URL:-https://main.ssss.nyc.mn/sb.sh}"
SB_SCRIPT_SHA256="${SB_SCRIPT_SHA256:-efa411871b77ac521ba2978db65846b8e375acd617b1df470b610f263d64b1d1}"
SB_TIMEOUT_SECONDS="${SB_TIMEOUT_SECONDS:-300}"


# --- UUID 处理函数 ---
handle_uuid_generation() {
  echo -e "${COLOR_MAGENTA}--- UUID 配置 ---${COLOR_RESET}"
  while true; do
    read_input "请输入您要使用的 UUID (留空则自动生成):" CUSTOM_UUID ""
    if [ -z "$CUSTOM_UUID" ]; then
      if command -v uuidgen &> /dev/null; then
        CUSTOM_UUID=$(uuidgen)
        echo -e "${COLOR_GREEN}  ✓ 已自动生成 UUID: ${COLOR_WHITE_BOLD}$CUSTOM_UUID${COLOR_RESET}"
        break
      fi
      echo -e "${COLOR_RED}  ✗ 错误: \`uuidgen\` 命令未找到。请安装 \`uuidgen\` 或手动提供 UUID。${COLOR_RESET}"
      continue
    fi
    if is_valid_uuid "$CUSTOM_UUID"; then
      echo -e "${COLOR_GREEN}  ✓ 将使用您提供的 UUID: ${COLOR_WHITE_BOLD}$CUSTOM_UUID${COLOR_RESET}"
      break
    fi
    echo -e "${COLOR_YELLOW}  ⚠ UUID 格式不正确（应为 8-4-4-4-12 位十六进制），请重新输入。${COLOR_RESET}"
    CUSTOM_UUID=""
  done
  echo
}

# --- 哪吒探针配置函数 (通用) ---
handle_nezha_config() {
    echo -e "${COLOR_MAGENTA}--- 哪吒探针配置 (可选) ---${COLOR_RESET}"
    read -p "$(echo -e ${COLOR_YELLOW}"[?] 是否配置哪吒探针? (y/N): "${COLOR_RESET})" configure_nezha
    if [[ "$(echo "$configure_nezha" | tr '[:upper:]' '[:lower:]')" == "y" ]]; then
      # 推荐模式下，默认使用解析命令的方式
      local default_nezha_method="1" # 1 for Parse
      local nezha_prompt_text="[?] 自动解析[1] 或 手动输入[2]? [${default_nezha_method} (自动解析)]: "
      if [ "$CURRENT_INSTALL_MODE" == "custom" ]; then
        default_nezha_method="2" # Custom mode defaults to manual
        nezha_prompt_text="[?] 自动解析[1] 或 手动输入[2]? [${default_nezha_method} (手动输入)]: "
      fi
      
      read -p "$(echo -e ${COLOR_YELLOW}"${nezha_prompt_text}"${COLOR_RESET})" nezha_input_choice
      nezha_input_choice=${nezha_input_choice:-$default_nezha_method} 

      if [[ "$nezha_input_choice" == "1" || "$(echo "$nezha_input_choice" | tr '[:upper:]' '[:lower:]')" == "p" ]]; then
        echo -e "${COLOR_CYAN}  请粘贴完整的哪吒 Agent 安装命令 (支持v0和v1):${COLOR_RESET}"
        read -r nezha_cmd_string
        
        # Check for v0 format (install_agent server port key)
        if echo "$nezha_cmd_string" | grep -q "install_agent"; then
            # Use awk to extract the 3 parameters after install_agent
            local params=$(echo "$nezha_cmd_string" | awk -F'install_agent' '{print $2}' | xargs)
            NEZHA_SERVER=$(echo "$params" | awk '{print $1}')
            NEZHA_PORT=$(echo "$params" | awk '{print $2}')
            NEZHA_KEY=$(echo "$params" | awk '{print $3}')

            if [ -n "$NEZHA_SERVER" ] && [ -n "$NEZHA_PORT" ] && [ -n "$NEZHA_KEY" ]; then
              echo -e "${COLOR_GREEN}  ✓ 已从 v0 命令解析:${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_SERVER: ${COLOR_WHITE_BOLD}${NEZHA_SERVER}${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_PORT:   ${COLOR_WHITE_BOLD}${NEZHA_PORT}${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_KEY:    ${COLOR_WHITE_BOLD}$(mask_secret "$NEZHA_KEY")${COLOR_RESET}"
            else
              echo -e "${COLOR_RED}  ✗ 未能从 v0 命令中解析出所有参数。请检查命令或选择手动输入。${COLOR_RESET}"
              NEZHA_SERVER=""; NEZHA_PORT=""; NEZHA_KEY=""
            fi
        # Check for v1 format (env NZ_SERVER=... NZ_CLIENT_SECRET=...)
        elif echo "$nezha_cmd_string" | grep -q "NZ_SERVER="; then
            NEZHA_SERVER_RAW=$(echo "$nezha_cmd_string" | grep -o 'NZ_SERVER=[^ ]*' | cut -d'=' -f2)
            NEZHA_KEY_RAW=$(echo "$nezha_cmd_string" | grep -o 'NZ_CLIENT_SECRET=[^ ]*' | cut -d'=' -f2)

            if [ -n "$NEZHA_SERVER_RAW" ] && [ -n "$NEZHA_KEY_RAW" ]; then
              NEZHA_SERVER="$NEZHA_SERVER_RAW"
              NEZHA_PORT="" # For v1 style command (port in server string), NEZHA_PORT should be empty for sb.sh
              NEZHA_KEY="$NEZHA_KEY_RAW"
              echo -e "${COLOR_GREEN}  ✓ 已从 v1 命令解析:${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_SERVER: ${COLOR_WHITE_BOLD}${NEZHA_SERVER}${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_PORT: (留空，端口已在SERVER中)${COLOR_RESET}"
              echo -e "${COLOR_GREEN}    NEZHA_KEY: ${COLOR_WHITE_BOLD}$(mask_secret "$NEZHA_KEY")${COLOR_RESET}"
            else
              echo -e "${COLOR_RED}  ✗ 未能从 v1 命令中解析出 NZ_SERVER 或 NZ_CLIENT_SECRET。请检查命令或选择手动输入。${COLOR_RESET}"
              NEZHA_SERVER=""; NEZHA_PORT=""; NEZHA_KEY=""
            fi
        else
            echo -e "${COLOR_RED}  ✗ 未知的命令格式。无法解析。请检查命令或选择手动输入。${COLOR_RESET}"
            NEZHA_SERVER=""; NEZHA_PORT=""; NEZHA_KEY=""
        fi
      elif [[ "$nezha_input_choice" == "2" || "$(echo "$nezha_input_choice" | tr '[:upper:]' '[:lower:]')" == "m" ]]; then # Manual input
        read_input "哪吒面板域名 (v1格式: nezha.xxx.com:8008; v0格式: nezha.xxx.com):" NEZHA_SERVER "" 
        read -p "$(echo -e ${COLOR_YELLOW}"[?] 您输入的哪吒面板域名是否已包含端口 (v1版特征)? (y/N): "${COLOR_RESET})" nezha_v1_style
        if [[ "$(echo "$nezha_v1_style" | tr '[:upper:]' '[:lower:]')" == "y" ]]; then
          NEZHA_PORT="" 
          echo -e "${COLOR_GREEN}  ✓ NEZHA_PORT 将留空 (v1 类型配置)。${COLOR_RESET}"
        else
          read_input "哪吒 Agent 端口 (v0 版使用, TLS端口: {443,8443,2096,2087,2083,2053}):" NEZHA_PORT "" 
        fi
        read_input "哪吒 NZ_CLIENT_SECRET (v1) 或 Agent 密钥 (v0):" NEZHA_KEY
      else
        echo -e "${COLOR_RED}  ✗ 无效的哪吒配置方式选择，将跳过。${COLOR_RESET}"
        NEZHA_SERVER=""; NEZHA_PORT=""; NEZHA_KEY=""
      fi
    else
      NEZHA_SERVER=""; NEZHA_PORT=""; NEZHA_KEY=""
      echo -e "${COLOR_YELLOW}  跳过哪吒探针配置。${COLOR_RESET}"
    fi
    echo
}


# --- 检查并安装 jq ---
check_and_install_jq() {
  if command -v jq &> /dev/null; then
    echo -e "${COLOR_GREEN}  ✓ jq 已安装。${COLOR_RESET}"
    return 0
  fi

  echo -e "${COLOR_YELLOW}  jq 未安装，尝试自动安装...${COLOR_RESET}"
  if command -v apt-get &> /dev/null; then
    echo -e "${COLOR_CYAN}  > 尝试使用 apt-get 安装 jq...${COLOR_RESET}"
    sudo apt-get update >/dev/null 2>&1
    sudo apt-get install jq -y >/dev/null 2>&1
  elif command -v yum &> /dev/null; then
    echo -e "${COLOR_CYAN}  > 尝试使用 yum 安装 jq...${COLOR_RESET}"
    sudo yum install jq -y >/dev/null 2>&1
  else
    echo -e "${COLOR_RED}  ✗ 未知的包管理器，无法自动安装 jq。${COLOR_RESET}"
    echo -e "${COLOR_YELLOW}  请手动安装 jq (例如: sudo apt-get install jq 或 sudo yum install jq)，然后重新运行脚本。${COLOR_RESET}"
    return 1 
  fi

  if command -v jq &> /dev/null; then
    echo -e "${COLOR_GREEN}  ✓ jq 安装成功!${COLOR_RESET}"
    return 0
  else
    echo -e "${COLOR_RED}  ✗ jq 安装失败。${COLOR_RESET}"
    echo -e "${COLOR_YELLOW}  请手动安装 jq，然后重新运行脚本。${COLOR_RESET}"
    return 1 
  fi
}

# --- 防火墙端口放行函数 ---
open_firewall_ports() {
  echo -e "${COLOR_CYAN}  正在尝试打开防火墙端口...${COLOR_RESET}"
  local ports_to_open=()
  [[ "$CFPORT" =~ ^[0-9]+$ ]] && ports_to_open+=("$CFPORT")
  [[ "$ARGO_PORT" =~ ^[0-9]+$ ]] && ports_to_open+=("$ARGO_PORT")
  [[ "$TUIC_PORT" =~ ^[0-9]+$ ]] && ports_to_open+=("$TUIC_PORT")
  [[ "$HY2_PORT" =~ ^[0-9]+$ ]] && ports_to_open+=("$HY2_PORT")
  [[ "$REALITY_PORT" =~ ^[0-9]+$ ]] && ports_to_open+=("$REALITY_PORT")

  if [ ${#ports_to_open[@]} -eq 0 ]; then echo -e "${COLOR_YELLOW}  未指定有效的数字端口，跳过防火墙配置。${COLOR_RESET}"; return; fi
  local unique_ports=($(echo "${ports_to_open[@]}" | tr ' ' '\n' | sort -u | tr '\n' ' ')); echo -e "${COLOR_CYAN}  计划配置的端口: ${unique_ports[*]}${COLOR_RESET}"; local firewall_configured=0
  if command -v ufw &> /dev/null && sudo ufw status | grep -q "Status: active"; then
    firewall_configured=1; echo -e "${COLOR_GREEN}  检测到 UFW 活动状态，正在配置规则...${COLOR_RESET}"
    for port in "${unique_ports[@]}"; do
      if sudo ufw allow "$port"/tcp >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已允许 TCP 端口 $port (UFW)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 允许 TCP 端口 $port (UFW) 失败。${COLOR_RESET}"; fi
      if sudo ufw allow "$port"/udp >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已允许 UDP 端口 $port (UFW)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 允许 UDP 端口 $port (UFW) 失败。${COLOR_RESET}"; fi
    done
  elif command -v firewall-cmd &> /dev/null && sudo systemctl is-active --quiet firewalld; then
    firewall_configured=1; echo -e "${COLOR_GREEN}  检测到 Firewalld 活动状态，正在配置规则...${COLOR_RESET}"
    for port in "${unique_ports[@]}"; do
      if sudo firewall-cmd --permanent --add-port="$port"/tcp >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已添加 TCP 端口 $port (Firewalld)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 添加 TCP 端口 $port (Firewalld) 失败。${COLOR_RESET}"; fi
      if sudo firewall-cmd --permanent --add-port="$port"/udp >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已添加 UDP 端口 $port (Firewalld)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 添加 UDP 端口 $port (Firewalld) 失败。${COLOR_RESET}"; fi
    done
    if sudo firewall-cmd --reload >/dev/null 2>&1; then echo -e "${COLOR_GREEN}  ✓ Firewalld 重载成功。${COLOR_RESET}"; else echo -e "${COLOR_RED}  ✗ Firewalld 重载失败。${COLOR_RESET}"; fi
  elif command -v iptables &> /dev/null; then
    firewall_configured=1; echo -e "${COLOR_GREEN}  未检测到活动的 UFW 或 Firewalld，尝试使用 iptables...${COLOR_RESET}"; echo -e "${COLOR_YELLOW}  注意: iptables 规则默认非持久化。${COLOR_RESET}"
    for port in "${unique_ports[@]}"; do
      if ! sudo iptables -C INPUT -p tcp --dport "$port" -j ACCEPT >/dev/null 2>&1; then if sudo iptables -A INPUT -p tcp --dport "$port" -j ACCEPT >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已允许 TCP 端口 $port (iptables)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 允许 TCP 端口 $port (iptables) 失败。${COLOR_RESET}"; fi; else echo -e "${COLOR_GREEN}    ✓ TCP 端口 $port (iptables) 规则已存在。${COLOR_RESET}"; fi
      if ! sudo iptables -C INPUT -p udp --dport "$port" -j ACCEPT >/dev/null 2>&1; then if sudo iptables -A INPUT -p udp --dport "$port" -j ACCEPT >/dev/null 2>&1; then echo -e "${COLOR_GREEN}    ✓ 已允许 UDP 端口 $port (iptables)。${COLOR_RESET}"; else echo -e "${COLOR_RED}    ✗ 允许 UDP 端口 $port (iptables) 失败。${COLOR_RESET}"; fi; else echo -e "${COLOR_GREEN}    ✓ UDP 端口 $port (iptables) 规则已存在。${COLOR_RESET}"; fi
    done; echo -e "${COLOR_YELLOW}  要使 iptables 规则持久化, 请使用 'iptables-save' 及相关工具。${COLOR_RESET}"
  fi
  if [ "$firewall_configured" -eq 0 ]; then echo -e "${COLOR_YELLOW}  未检测到 UFW, Firewalld 或 iptables。请手动开放端口: ${unique_ports[*]}${COLOR_RESET}"; fi
  echo
}


# --- 执行部署函数 ---
run_deployment() {
  print_header "开始部署流程" "${COLOR_CYAN}" 
  echo -e "${COLOR_CYAN}  当前配置预览 (模式: ${CURRENT_INSTALL_MODE}):${COLOR_RESET}"
  echo -e "    ${COLOR_WHITE_BOLD}UUID:${COLOR_RESET} $CUSTOM_UUID"
  echo -e "    ${COLOR_WHITE_BOLD}哪吒服务器:${COLOR_RESET} $NEZHA_SERVER"
  echo -e "    ${COLOR_WHITE_BOLD}哪吒端口:${COLOR_RESET} $NEZHA_PORT"
  echo -e "    ${COLOR_WHITE_BOLD}哪吒密钥:${COLOR_RESET} $(mask_secret "$NEZHA_KEY")"
  echo -e "    ${COLOR_WHITE_BOLD}Argo域名:${COLOR_RESET} $ARGO_DOMAIN"
  echo -e "    ${COLOR_WHITE_BOLD}Argo授权:${COLOR_RESET} $(mask_secret "$ARGO_AUTH")"
  echo -e "    ${COLOR_WHITE_BOLD}Argo端口:${COLOR_RESET} $ARGO_PORT"
  echo -e "    ${COLOR_WHITE_BOLD}节点名称 (NAME):${COLOR_RESET} $NAME"
  echo -e "    ${COLOR_WHITE_BOLD}主优选IP (CFIP):${COLOR_RESET} $CFIP (端口: $CFPORT)"
  echo -e "    ${COLOR_WHITE_BOLD}优选IP列表:${COLOR_RESET} ${PREFERRED_ADD_LIST[*]}"
  echo -e "    ${COLOR_WHITE_BOLD}TG Chat ID:${COLOR_RESET} $CHAT_ID"
  echo -e "    ${COLOR_WHITE_BOLD}TG Bot Token:${COLOR_RESET} $(mask_secret "$BOT_TOKEN")"
  echo -e "    ${COLOR_WHITE_BOLD}上传 URL:${COLOR_RESET} $UPLOAD_URL"
  echo -e "    ${COLOR_WHITE_BOLD}Sub文件路径 (FILE_PATH):${COLOR_RESET} $FILE_PATH"
  echo -e "    ${COLOR_WHITE_BOLD}TUIC端口:${COLOR_RESET} $TUIC_PORT"
  echo -e "    ${COLOR_WHITE_BOLD}HY2端口:${COLOR_RESET} $HY2_PORT"
  echo -e "    ${COLOR_WHITE_BOLD}REALITY端口:${COLOR_RESET} $REALITY_PORT"
  print_separator

  open_firewall_ports

  export UUID="$CUSTOM_UUID"; export NEZHA_SERVER="$NEZHA_SERVER"; export NEZHA_PORT="$NEZHA_PORT"; export NEZHA_KEY="$NEZHA_KEY"
  export ARGO_DOMAIN="$ARGO_DOMAIN"; export ARGO_AUTH="$ARGO_AUTH"; export ARGO_PORT="$ARGO_PORT"; export NAME="$NAME"
  export CFIP="$CFIP"; export CFPORT="$CFPORT"; export CHAT_ID="$CHAT_ID"; export BOT_TOKEN="$BOT_TOKEN"
  export UPLOAD_URL="$UPLOAD_URL"; export FILE_PATH="$FILE_PATH"; export TUIC_PORT="$TUIC_PORT"
  export HY2_PORT="$HY2_PORT"; export REALITY_PORT="$REALITY_PORT"

  SB_SCRIPT_PATH="/tmp/sb_core_script_$(date +%s%N).sh" 
  TMP_SB_OUTPUT_FILE=$(mktemp)
  if [ -z "$TMP_SB_OUTPUT_FILE" ]; then echo -e "${COLOR_RED}  ✗ 错误: 无法创建临时文件。${COLOR_RESET}"; exit 1; fi

  echo -e "${COLOR_CYAN}  > 正在下载核心脚本...${COLOR_RESET}"
  local sb_ready=0
  if curl -Lso "$SB_SCRIPT_PATH" "$SB_SCRIPT_URL"; then
    chmod +x "$SB_SCRIPT_PATH"
    if [ -n "$SB_SCRIPT_SHA256" ] && command -v sha256sum >/dev/null 2>&1; then
      local actual_sha256
      actual_sha256=$(sha256sum "$SB_SCRIPT_PATH" | awk '{print $1}')
      if [ "$actual_sha256" != "$SB_SCRIPT_SHA256" ]; then
        echo -e "${COLOR_RED}  ✗ 核心脚本 SHA256 校验失败，已删除下载文件，拒绝执行。${COLOR_RESET}"
        echo -e "${COLOR_YELLOW}  可能原因：上游更新了核心脚本。请核对内容后更新 SB_SCRIPT_SHA256 再重试。${COLOR_RESET}"
        rm -f "$SB_SCRIPT_PATH"
        echo "Error: sb.sh checksum mismatch." > "$TMP_SB_OUTPUT_FILE"
      else
        echo -e "${COLOR_GREEN}  ✓ 下载完成，SHA256 校验通过。${COLOR_RESET}"
        sb_ready=1
      fi
    else
      echo -e "${COLOR_YELLOW}  警告：未配置 SB_SCRIPT_SHA256 或缺少 sha256sum，已跳过校验。${COLOR_RESET}"
      echo -e "${COLOR_GREEN}  ✓ 下载完成。${COLOR_RESET}"
      sb_ready=1
    fi
  else
    echo -e "${COLOR_RED}  ✗ 错误: 下载核心脚本失败。${COLOR_RESET}"; echo "Error: sb.sh download failed." > "$TMP_SB_OUTPUT_FILE"
  fi

  if [ "$sb_ready" -eq 1 ]; then
    echo -e "${COLOR_CYAN}  > 正在执行核心脚本 (此过程可能需要一些时间，请耐心等待)...${COLOR_RESET}"

    bash "$SB_SCRIPT_PATH" > "$TMP_SB_OUTPUT_FILE" 2>&1 &
    SB_PID=$!

    TIMEOUT_SECONDS=$SB_TIMEOUT_SECONDS; elapsed_time=0; # 超时默认 300 秒，可用环境变量 SB_TIMEOUT_SECONDS 覆盖
    local progress_chars="/-\\|"; local char_idx=0
    
    echo -e "${COLOR_YELLOW}  核心脚本正在执行 (PID: $SB_PID)... (超时: ${TIMEOUT_SECONDS}s)${COLOR_RESET}"
    while ps -p $SB_PID > /dev/null && [ "$elapsed_time" -lt "$TIMEOUT_SECONDS" ]; do
      printf "\r${COLOR_YELLOW}  [执行中 ${progress_chars:$char_idx:1}] (已用时: ${elapsed_time}s)${COLOR_RESET}"; 
      char_idx=$(((char_idx + 1) % ${#progress_chars}))
      sleep 1
      elapsed_time=$((elapsed_time + 1))
    done
    printf "\r${COLOR_GREEN}  [核心脚本执行完毕或超时]                                                  ${COLOR_RESET}\n"
    
    SB_EXEC_EXIT_CODE=0 
    if ps -p $SB_PID > /dev/null; then 
      echo -e "${COLOR_RED}  ✗ 核心脚本 (PID: $SB_PID) 执行超时或卡住，尝试终止...${COLOR_RESET}"; kill -SIGTERM $SB_PID; sleep 2 
      if ps -p $SB_PID > /dev/null; then kill -SIGKILL $SB_PID; sleep 1; fi
      if ps -p $SB_PID > /dev/null; then echo -e "${COLOR_RED}    ✗ 无法终止。${COLOR_RESET}"; SB_EXEC_EXIT_CODE=1; else echo -e "${COLOR_GREEN}    ✓ 已终止。${COLOR_RESET}"; fi
    else 
      echo -e "${COLOR_GREEN}  ✓ 核心脚本 (PID: $SB_PID) 已执行完毕。${COLOR_RESET}"; wait $SB_PID; SB_EXEC_EXIT_CODE=$? 
      if [ "$SB_EXEC_EXIT_CODE" -ne 0 ]; then echo -e "${COLOR_RED}  警告: 核心脚本退出码为 $SB_EXEC_EXIT_CODE。${COLOR_RESET}"; fi
    fi
    
    rm "$SB_SCRIPT_PATH"
  fi
  
  sleep 0.5; RAW_SB_OUTPUT=$(cat "$TMP_SB_OUTPUT_FILE"); rm "$TMP_SB_OUTPUT_FILE"; echo

  print_header "部署结果分析与链接生成" "${COLOR_CYAN}" 
  if [ -z "$RAW_SB_OUTPUT" ]; then echo -e "${COLOR_RED}  ✗ 错误: 未能捕获到核心脚本的任何输出。${COLOR_RESET}"; else
    if ! check_and_install_jq; then echo -e "${COLOR_RED}  ✗ jq 安装或检测失败。部分功能可能受影响。${COLOR_RESET}"; fi; echo
    echo -e "${COLOR_MAGENTA}--- 核心脚本执行结果摘要 ---${COLOR_RESET}"
    ARGO_DOMAIN_OUTPUT=$(echo "$RAW_SB_OUTPUT" | grep "ArgoDomain:"); if [ -n "$ARGO_DOMAIN_OUTPUT" ]; then ARGO_ACTUAL_DOMAIN=$(echo "$ARGO_DOMAIN_OUTPUT" | awk -F': ' '{print $2}'); echo -e "${COLOR_CYAN}  Argo 域名:${COLOR_RESET} ${COLOR_WHITE_BOLD}${ARGO_ACTUAL_DOMAIN}${COLOR_RESET}"; else echo -e "${COLOR_YELLOW}  未检测到 Argo 域名。${COLOR_RESET}"; ARGO_ACTUAL_DOMAIN=""; fi
    ORIGINAL_VMESS_LINK=$(echo "$RAW_SB_OUTPUT" | grep "vmess://" | head -n 1); declare -a GENERATED_VMESS_LINKS_ARRAY=()
    if [ -z "$ORIGINAL_VMESS_LINK" ]; then echo -e "${COLOR_YELLOW}  未检测到 VMess 链接。${COLOR_RESET}"; else
      echo -e "${COLOR_GREEN}  正在处理 VMess 配置链接...${COLOR_RESET}"
      if ! command -v jq &> /dev/null; then echo -e "${COLOR_YELLOW}  警告: 'jq' 命令仍然不可用。${COLOR_RESET}"; elif ! command -v base64 &> /dev/null; then echo -e "${COLOR_RED}  错误: 'base64' 命令未找到。${COLOR_RESET}"; else
        BASE64_DECODE_CMD="base64 -d"; BASE64_ENCODE_CMD="base64 -w0"; if [[ "$(uname)" == "Darwin" ]]; then BASE64_DECODE_CMD="base64 -D"; BASE64_ENCODE_CMD="base64"; fi
        BASE64_PART=$(echo "$ORIGINAL_VMESS_LINK" | sed 's/vmess:\/\///'); JSON_CONFIG=$($BASE64_DECODE_CMD <<< "$BASE64_PART" 2>/dev/null) 
        if [ -z "$JSON_CONFIG" ]; then echo -e "${COLOR_RED}    ✗ VMess 链接解码失败。${COLOR_RESET}"; else
          ORIGINAL_PS=$(echo "$JSON_CONFIG" | jq -r .ps 2>/dev/null); if [[ -z "$ORIGINAL_PS" || "$ORIGINAL_PS" == "null" ]]; then ORIGINAL_PS="节点"; fi
          if [ ${#PREFERRED_ADD_LIST[@]} -eq 0 ]; then PREFERRED_ADD_LIST=("cloudflare.182682.xyz" "joeyblog.net"); echo -e "${COLOR_YELLOW}    警告: 优选IP列表为空，使用默认。${COLOR_RESET}"; fi
          UNIQUE_PREFERRED_ADD_LIST=($(echo "${PREFERRED_ADD_LIST[@]}" | tr ' ' '\n' | sort -u | tr '\n' ' ')); echo -e "${COLOR_GREEN}  生成的多个优选地址 VMess 配置链接:${COLOR_RESET}"
          for target_add in "${UNIQUE_PREFERRED_ADD_LIST[@]}"; do
            SANITIZED_TARGET_ADD=$(echo "$target_add" | sed 's/[^a-zA-Z0-9_.-]/_/g'); NEW_PS="${ORIGINAL_PS}-优选-${SANITIZED_TARGET_ADD}"
            MODIFIED_JSON=$(echo "$JSON_CONFIG" | jq --arg new_add "$target_add" --arg new_ps "$NEW_PS" '.add = $new_add | .ps = $new_ps')
            if [ -n "$MODIFIED_JSON" ]; then MODIFIED_BASE64=$(echo -n "$MODIFIED_JSON" | $BASE64_ENCODE_CMD); GENERATED_VMESS_LINK="vmess://${MODIFIED_BASE64}"; echo -e "    ${COLOR_WHITE_BOLD}${GENERATED_VMESS_LINK}${COLOR_RESET}"; GENERATED_VMESS_LINKS_ARRAY+=("$GENERATED_VMESS_LINK"); else echo -e "${COLOR_YELLOW}      为地址 $target_add 生成 VMess 失败。${COLOR_RESET}"; fi
          done
        fi
      fi
    fi; echo
    
    echo -e "${COLOR_MAGENTA}--- 其他协议链接 (如果生成) ---${COLOR_RESET}"
    TUIC_LINKS=$(echo "$RAW_SB_OUTPUT" | grep "tuic://"); if [ -n "$TUIC_LINKS" ]; then echo -e "${COLOR_GREEN}  TUIC 链接:${COLOR_RESET}"; echo "$TUIC_LINKS" | while IFS= read -r line; do echo -e "    ${COLOR_WHITE_BOLD}$line${COLOR_RESET}"; done; fi
    HY2_LINKS=$(echo "$RAW_SB_OUTPUT" | grep "hysteria2://"); if [ -n "$HY2_LINKS" ]; then echo -e "${COLOR_GREEN}  Hysteria2 链接:${COLOR_RESET}"; echo "$HY2_LINKS" | while IFS= read -r line; do echo -e "    ${COLOR_WHITE_BOLD}$line${COLOR_RESET}"; done; fi
    VLESS_REALITY_LINKS=$(echo "$RAW_SB_OUTPUT" | grep -E "vless://[^\"]*reality"); if [ -n "$VLESS_REALITY_LINKS" ]; then echo -e "${COLOR_GREEN}  VLESS (Reality) 链接:${COLOR_RESET}"; echo "$VLESS_REALITY_LINKS" | while IFS= read -r line; do echo -e "    ${COLOR_WHITE_BOLD}$line${COLOR_RESET}"; done; fi
    echo

    if [ ${#GENERATED_VMESS_LINKS_ARRAY[@]} -gt 0 ]; then
      if ! command -v jq &> /dev/null; then echo -e "${COLOR_YELLOW}  警告: 'jq' 未找到，无法生成 Clash 订阅。${COLOR_RESET}"; else
        echo -e "${COLOR_YELLOW}  注意：Clash 订阅经第三方转换站 api.wcc.best 生成，VMess 链接（含 UUID）会被发送到该站。${COLOR_RESET}"
        echo -e "${COLOR_MAGENTA}--- Clash 订阅链接 (通过 api.wcc.best) ---${COLOR_RESET}"
        RAW_VMESS_STRING=""; for i in "${!GENERATED_VMESS_LINKS_ARRAY[@]}"; do RAW_VMESS_STRING+="${GENERATED_VMESS_LINKS_ARRAY[$i]}"; if [ $i -lt $((${#GENERATED_VMESS_LINKS_ARRAY[@]} - 1)) ]; then RAW_VMESS_STRING+="|"; fi; done
        ENCODED_VMESS_STRING=$(echo -n "$RAW_VMESS_STRING" | jq -Rr @uri); CONFIG_URL_RAW="https://raw.githubusercontent.com/byJoey/test/refs/heads/main/tist.ini"; CONFIG_URL_ENCODED=$(echo -n "$CONFIG_URL_RAW" | jq -Rr @uri)
        CLASH_API_BASE_URL="https://api.wcc.best/sub"; CLASH_API_PARAMS="target=clash&url=${ENCODED_VMESS_STRING}&insert=false&config=${CONFIG_URL_ENCODED}&emoji=true&list=false&tfo=false&scv=true&fdn=false&expand=true&sort=false&new_name=true"
        FINAL_CLASH_API_URL="${CLASH_API_BASE_URL}?${CLASH_API_PARAMS}"; echo -e "${COLOR_GREEN}  ✓ Clash 订阅 URL:${COLOR_RESET}"; echo -e "    ${COLOR_WHITE_BOLD}${FINAL_CLASH_API_URL}${COLOR_RESET}"
      fi
    else echo -e "${COLOR_YELLOW}  没有可用的 VMess 链接来生成 Clash 订阅。${COLOR_RESET}"; fi; echo
    SUB_SAVE_STATUS=$(echo "$RAW_SB_OUTPUT" | grep "\.\/\.tmp\/sub\.txt saved successfully"); if [ -n "$SUB_SAVE_STATUS" ]; then echo -e "${COLOR_GREEN}  ✓ 订阅文件 (.tmp/sub.txt):${COLOR_RESET} 已成功保存。"; fi
    INSTALL_COMPLETE_MSG=$(echo "$RAW_SB_OUTPUT" | grep "安装完成" | head -n 1); if [ -n "$INSTALL_COMPLETE_MSG" ]; then echo -e "${COLOR_GREEN}  ✓ 状态:${COLOR_RESET} $INSTALL_COMPLETE_MSG"; fi
    UNINSTALL_CMD_MSG=$(echo "$RAW_SB_OUTPUT" | grep "一键卸载命令："); if [ -n "$UNINSTALL_CMD_MSG" ]; then UNINSTALL_ACTUAL_CMD=$(echo "$UNINSTALL_CMD_MSG" | sed 's/一键卸载命令：//' | awk '{$1=$1;print}'); echo -e "${COLOR_RED}  一键卸载命令:${COLOR_RESET} ${COLOR_WHITE_BOLD}${UNINSTALL_ACTUAL_CMD}${COLOR_RESET}"; fi
  fi 
  print_header "部署完成与支持信息" "${COLOR_GREEN}" 
  echo -e "${COLOR_GREEN}  IBM-sb-ws 节点部署流程已执行完毕!${COLOR_RESET}"
  echo
  echo -e "${COLOR_GREEN}  感谢使用! 如有问题或建议，请联系:${COLOR_RESET}"
  echo -e "${COLOR_GREEN}    Joey's Feedback TG: ${COLOR_WHITE_BOLD}https://t.me/+ft-zI76oovgwNmRh${COLOR_RESET}"
  print_separator
}


# --- 推荐安装共用的输入收集与默认值 ---
# 推荐模式与非法输入回落共用；自定义模式的哪吒默认手动输入、优选 IP 默认值算法不同，故不共用。
collect_common_inputs() {
  handle_uuid_generation
  handle_nezha_config

  local default_ips="cloudflare.182682.xyz,joeyblog.net"
  read_input "请输入优选IP或域名列表 (逗号隔开, 留空则使用默认: ${default_ips}):" USER_PREFERRED_IPS_INPUT "${default_ips}"

  PREFERRED_ADD_LIST=()
  IFS=',' read -r -a temp_array <<< "$USER_PREFERRED_IPS_INPUT"
  for item in "${temp_array[@]}"; do
    trimmed_item=$(echo "$item" | xargs)
    if [ -n "$trimmed_item" ]; then
        PREFERRED_ADD_LIST+=("$trimmed_item")
    fi
  done
}

apply_recommended_defaults() {
  # 推荐模式不配 Argo 固定隧道、TG 推送与上传，节点名固定为 ibm
  ARGO_DOMAIN=""; ARGO_AUTH=""
  NAME="ibm"
  if [ ${#PREFERRED_ADD_LIST[@]} -gt 0 ]; then
      CFIP="${PREFERRED_ADD_LIST[0]}"
  else
      CFIP="cloudflare.182682.xyz"
  fi
  CFPORT="443"
  CHAT_ID=""; BOT_TOKEN=""; UPLOAD_URL=""
  FILE_PATH='./temp'; ARGO_PORT='8005'; TUIC_PORT=''; HY2_PORT=''; REALITY_PORT='8008'
}


# --- 主菜单 ---
print_header "IBM-sb-ws 部署模式选择" "${COLOR_CYAN}" 
echo -e "${COLOR_WHITE_BOLD}  1) 推荐安装${COLOR_RESET} (可配置UUID、优选IP、哪吒探针)" # Updated description
echo -e "${COLOR_WHITE_BOLD}  2) 自定义安装${COLOR_RESET} (手动配置所有参数)" 
echo -e "${COLOR_WHITE_BOLD}  Q) 退出脚本${COLOR_RESET}"
print_separator
read -p "$(echo -e ${COLOR_YELLOW}"请输入选项 [1]: "${COLOR_RESET})" main_choice
main_choice=${main_choice:-1} 

case "$main_choice" in
  1)
    CURRENT_INSTALL_MODE="recommended"
    echo
    print_header "推荐安装模式" "${COLOR_MAGENTA}"
    echo -e "${COLOR_CYAN}此模式将使用核心配置。节点名称默认为 'ibm'。${COLOR_RESET}"
    echo

    collect_common_inputs
    apply_recommended_defaults
    run_deployment
    ;;
  2) 
    CURRENT_INSTALL_MODE="custom"
    echo
    print_header "自定义安装模式" "${COLOR_MAGENTA}"
    echo -e "${COLOR_CYAN}此模式允许您手动配置各项参数。${COLOR_RESET}"
    echo
    handle_uuid_generation 
    
    # Nezha config for custom mode
    handle_nezha_config # Use the common Nezha handler

    echo -e "${COLOR_MAGENTA}--- Argo 隧道配置 (可选) ---${COLOR_RESET}"
    read -p "$(echo -e ${COLOR_YELLOW}"[?] 是否配置 Argo 隧道? (y/N): "${COLOR_RESET})" configure_section
    if [[ "$(echo "$configure_section" | tr '[:upper:]' '[:lower:]')" == "y" ]]; then
      read_input "Argo 域名 (留空则启用临时隧道):" ARGO_DOMAIN ""
      if [ -n "$ARGO_DOMAIN" ]; then 
        read_input "Argo Token 或 JSON:" ARGO_AUTH "" "" "secret"
      else
        ARGO_AUTH="" 
        echo -e "${COLOR_GREEN}  ✓ 将使用 Argo 临时隧道，无需 ARGO_AUTH。${COLOR_RESET}"
      fi
    else
      ARGO_DOMAIN=""; ARGO_AUTH=""
      echo -e "${COLOR_YELLOW}  跳过 Argo 隧道配置。${COLOR_RESET}"
    fi
    echo
    
    echo -e "${COLOR_MAGENTA}--- 核心参数配置 ---${COLOR_RESET}" 
    read_input "节点名称:" NAME "${NAME}" 
      
    DEFAULT_PREFERRED_IPS_CUST_BASE="cloudflare.182682.xyz,joeyblog.net"
    if [ -n "$CFIP" ] && [[ "$CFIP" != "cloudflare.182682.xyz" ]]; then
        DEFAULT_PREFERRED_IPS_CUST_STR="$CFIP,joeyblog.net,cloudflare.182682.xyz"
    elif [ -n "$CFIP" ]; then 
        DEFAULT_PREFERRED_IPS_CUST_STR="$CFIP,joeyblog.net"
    else 
        DEFAULT_PREFERRED_IPS_CUST_STR="$DEFAULT_PREFERRED_IPS_CUST_BASE"
    fi
    DEFAULT_PREFERRED_IPS_CUST_DISPLAY=$(echo "$DEFAULT_PREFERRED_IPS_CUST_STR" | tr ',' '\n' | sort -u | paste -sd, -)
    read_input "请输入优选IP或域名列表 (逗号隔开, 留空则使用: ${DEFAULT_PREFERRED_IPS_CUST_DISPLAY}):" USER_PREFERRED_IPS_INPUT_CUST "${DEFAULT_PREFERRED_IPS_CUST_DISPLAY}"

    PREFERRED_ADD_LIST=() 
    IFS=',' read -r -a temp_array_cust <<< "$USER_PREFERRED_IPS_INPUT_CUST"
    for item in "${temp_array_cust[@]}"; do
      trimmed_item_cust=$(echo "$item" | xargs) 
      if [ -n "$trimmed_item_cust" ]; then 
          PREFERRED_ADD_LIST+=("$trimmed_item_cust")
      fi
    done
      
    if [ ${#PREFERRED_ADD_LIST[@]} -gt 0 ]; then
        CFIP="${PREFERRED_ADD_LIST[0]}" 
        read_port_input "为主优选IP (${CFIP}) 设置端口 (默认443):" CFPORT "443" # Default for CFPORT is 443
    else
        echo -e "${COLOR_YELLOW}警告: 优选IP列表为空。CFIP 将保持其当前值 '${CFIP}'。${COLOR_RESET}"
        if [ -z "$CFIP" ]; then CFPORT=""; else CFPORT="443"; fi 
    fi
    
    read_port_input "Argo 端口 (固定隧道用, 需与 CF 后台对应, 留空不配置):" ARGO_PORT "" # Default empty
    read_input "Sub 文件保存路径 (FILE_PATH):" FILE_PATH "${FILE_PATH}"

    echo
    echo -e "${COLOR_MAGENTA}--- 额外协议端口配置 (可选, 支持多端口玩具, 留空不配置) ---${COLOR_RESET}"
    read_port_input "TUIC 端口:" TUIC_PORT "" # Default empty
    read_port_input "Hysteria2 端口:" HY2_PORT "" # Default empty
    read_port_input "REALITY 端口:" REALITY_PORT "" # Default empty


    echo
    echo -e "${COLOR_MAGENTA}--- Telegram推送配置 (可选) ---${COLOR_RESET}"
    read_input "Telegram Chat ID (可选):" CHAT_ID ""
    if [ -n "$CHAT_ID" ]; then 
      read_input "Telegram Bot Token (可选,需与Chat ID一同填写):" BOT_TOKEN "" "" "secret"
    else
      BOT_TOKEN="" 
    fi
    echo
    echo -e "${COLOR_MAGENTA}--- 节点信息上传 (可选) ---${COLOR_RESET}"
    read_input "节点信息上传 URL (可选, merge-sub 地址):" UPLOAD_URL ""
    
    run_deployment
    ;;
  [Qq]*) 
    echo -e "${COLOR_GREEN}已退出向导。感谢使用!${COLOR_RESET}"
    exit 0
    ;;
  *)
    echo -e "${COLOR_RED}无效选项，将执行推荐安装。${COLOR_RESET}"
    CURRENT_INSTALL_MODE="recommended" # Ensure mode is set for fallback
    echo
    print_header "推荐安装模式 (默认执行)" "${COLOR_MAGENTA}"
    echo -e "${COLOR_CYAN}此模式将使用最简配置。节点名称默认为 'ibm'。${COLOR_RESET}"
    echo

    collect_common_inputs
    apply_recommended_defaults
    run_deployment
    ;;
esac
exit 0
