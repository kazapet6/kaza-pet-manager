[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Servidor,
  [Parameter(Mandatory)][string]$CertificadoRaiz,
  [string]$PastaPg = 'C:/Program Files/PostgreSQL/17/bin',
  [switch]$SomenteVerificar
)
$ErrorActionPreference = 'Stop'
$projeto = 'fdnjhnzigveoypdkdwkq'
if ($Servidor -eq "db.$projeto.supabase.co") {
  $usuario = 'postgres'
} elseif ($Servidor -match '^aws-[0-9]+-us-east-2\.pooler\.supabase\.com$') {
  $usuario = "postgres.$projeto"
} else {
  throw 'Use a conexão direta ou o Session Pooler 5432 conferido no painel de produção.'
}

$certificado = (Resolve-Path -LiteralPath $CertificadoRaiz).Path
$psql = Join-Path $PastaPg 'psql.exe'
$pgdump = Join-Path $PastaPg 'pg_dump.exe'
$pgrestore = Join-Path $PastaPg 'pg_restore.exe'
$pgdumpall = Join-Path $PastaPg 'pg_dumpall.exe'
$processo = [EnvironmentVariableTarget]::Process
$parametrosPg = @{
  PGHOST = $Servidor
  PGPORT = '5432'
  PGUSER = $usuario
  PGDATABASE = 'postgres'
  PGSSLMODE = 'verify-full'
  PGSSLROOTCERT = $certificado
  PGCONNECT_TIMEOUT = '10'
  PGSERVICE = $null
  PGHOSTADDR = $null
  PGOPTIONS = $null
  PGSSLCERT = $null
  PGSSLKEY = $null
}
$anterior = @{}
foreach ($nome in ($parametrosPg.Keys + @('PGPASSWORD'))) {
  $anterior[$nome] = [Environment]::GetEnvironmentVariable($nome, $processo)
}

$senha = Read-Host 'Senha atual do PostgreSQL de produção' -AsSecureString
$ponteiro = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($senha)
try {
  foreach ($nome in $parametrosPg.Keys) {
    [Environment]::SetEnvironmentVariable($nome, $parametrosPg[$nome], $processo)
  }
  [Environment]::SetEnvironmentVariable('PGPASSWORD', [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ponteiro), $processo)
  $identidade = & $psql -X -w -At -v ON_ERROR_STOP=1 -c "
    BEGIN READ ONLY;
    SELECT CASE WHEN current_database() = 'postgres'
      AND current_setting('server_version_num')::int / 10000 = 17
      AND to_regclass('public.mensageria_webhook_itens_meta') IS NOT NULL
      AND to_regclass('auth.users') IS NOT NULL
      AND to_regclass('storage.objects') IS NOT NULL
      AND to_regprocedure('public.mensageria_persistir_webhook_meta(text,jsonb,text,jsonb)') IS NOT NULL
      THEN 'KAZA_PRODUCAO' ELSE 'INCOMPATIVEL' END;
    ROLLBACK;"
  if ($LASTEXITCODE -ne 0 -or $identidade -notcontains 'KAZA_PRODUCAO') {
    throw 'Conexão somente leitura ou verificação do esquema falhou. Dump não iniciado.'
  }
  if ($SomenteVerificar) { Write-Output 'Conexão somente leitura validada.'; return }

  $destino = Join-Path $env:LOCALAPPDATA ('KazaPet-Backups-Privados/producao-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
  New-Item -ItemType Directory -Path $destino | Out-Null
  $acl = Get-Acl -LiteralPath $destino
  $acl.SetAccessRuleProtection($true, $false)
  $titular = [Security.Principal.WindowsIdentity]::GetCurrent().User
  $regra = [Security.AccessControl.FileSystemAccessRule]::new($titular, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
  $acl.SetAccessRule($regra)
  Set-Acl -LiteralPath $destino -AclObject $acl

  $dump = Join-Path $destino 'banco.dump'
  & $pgdump -w --format=custom --file=$dump
  if ($LASTEXITCODE -ne 0) { throw "Dump incompleto. Diretório privado: $destino" }
  & $pgdumpall -w --roles-only --no-role-passwords --file=(Join-Path $destino 'roles.sql')
  if ($LASTEXITCODE -ne 0) { throw "Inventário de papéis incompleto. Diretório privado: $destino" }
  & $pgrestore --list $dump | Set-Content (Join-Path $destino 'toc.txt') -Encoding utf8
  if ($LASTEXITCODE -ne 0) { throw "Leitura do arquivo falhou. Diretório privado: $destino" }
  Get-ChildItem -LiteralPath $destino -File | Get-FileHash -Algorithm SHA256 |
    Select-Object @{n='arquivo';e={Split-Path $_.Path -Leaf}}, Hash |
    ConvertTo-Json | Set-Content (Join-Path $destino 'sha256.json') -Encoding utf8

  Write-Output "Dump e manifesto em $destino. Restauração isolada ainda necessária."
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ponteiro)
  $senha.Dispose()
  foreach ($nome in $anterior.Keys) {
    [Environment]::SetEnvironmentVariable($nome, $anterior[$nome], $processo)
  }
}
