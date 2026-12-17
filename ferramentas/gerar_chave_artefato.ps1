<#
Gera o par de chaves do artefato cifrado do monitor de GEO (MOT-418, PR B) e o grava no GitHub, sem a chave
privada passar pela tela, por argumento ou por arquivo fora de uma pasta temporária.

- a PÚBLICA vai para a variável do repositório GEO_ARTEFATO_CHAVE_PUBLICA (não é segredo; o job "rodar" cifra com ela);
- a PRIVADA vai para o segredo GEO_ARTEFATO_CHAVE_PRIVADA do environment geo-banco (só o job "gravar", na main, a lê).

Antes: o environment geo-banco tem que existir (Settings > Environments, regra de branch: só main), a
SUPABASE_SECRET_KEY tem que estar nele e não no nível do repositório, e o gh tem que estar logado com permissão de
admin no repositório. O script para se não achar o gpg ou o gh, se o environment não existir ou aceitar outra branch
além da main, ou se SUPABASE_SECRET_KEY ou GEO_ARTEFATO_CHAVE_PRIVADA estiverem no nível do repositório.

Rodar uma vez, com o geo-monitor pausado. Rodar de novo troca o par: o artefato de antes (no máximo 7 dias) deixa de
abrir, o que não faz falta. A privada não fica em lugar nenhum além do GitHub: para ler um artefato à mão, gera-se
outro par.

Uso:  powershell -ExecutionPolicy Bypass -File ferramentas\gerar_chave_artefato.ps1
      (antes, só as conferências, sem gerar nada: o mesmo com -SoConferir)
#>
param(
    [string]$Repositorio = "MotimPR/motim-saas",
    [string]$Environment = "geo-banco",
    # Ensaio: gera o par e mostra só a impressão digital, sem tocar no GitHub (para conferir o gpg da máquina).
    [switch]$Ensaio,
    # SoConferir: só as conferências do GitHub (environment, regra de branch, segredos do repositório), só leitura;
    # não gera nem grava nada.
    [switch]$SoConferir
)
# Sem redirecionar o stderr dos programas: no PowerShell 5.1, 2> com "Stop" vira erro ao primeiro aviso do gpg.
$ErrorActionPreference = "Stop"

function Find-Gpg {
    $achado = Get-Command gpg -ErrorAction SilentlyContinue
    if ($achado) { return $achado.Source }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, "$env:LOCALAPPDATA\Programs")) {
        if (-not $base) { continue }
        $candidato = Join-Path $base "Git\usr\bin\gpg.exe"
        if (Test-Path $candidato) { return $candidato }
    }
    throw "gpg não encontrado. Instale o Git for Windows (traz usr\bin\gpg.exe) ou o Gpg4win e rode de novo."
}

# O gpg do Git (msys) só acha o próprio agente com a pasta no formato /c/...
function ConvertTo-GpgPath([string]$Gpg, [string]$Pasta) {
    if ($Gpg -notmatch '\\usr\\bin\\gpg\.exe$') { return $Pasta }
    $unidade = $Pasta.Substring(0, 1).ToLower()
    return "/$unidade" + $Pasta.Substring(2).Replace('\', '/')
}

$gpg = Find-Gpg
$gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
if (-not $gh) { throw "gh não encontrado." }
# O JSON do gh é lido no PowerShell, sem --jq: o Windows PowerShell 5.1 tira as aspas de dentro de um argumento
# passado a um programa nativo, e um filtro como join(",") chegava ao gh como join(,) (17/12, ao rodar de verdade).
function Read-GhJson([string[]]$Argumentos, [string]$Erro) {
    $saida = & $gh @Argumentos
    if ($LASTEXITCODE -ne 0) { throw $Erro }
    return (($saida -join "`n") | ConvertFrom-Json)
}

function Assert-Environment {
    # O environment só protege a chave se existir com a regra de branch "só main" E se nenhum segredo de mesmo nome
    # ficar no nível do repositório, que qualquer branch lê (revisão da #91).
    $ambiente = Read-GhJson @("api", "repos/$Repositorio/environments/$Environment") `
        "O environment '$Environment' não existe em $Repositorio (ou o gh não tem acesso). Crie-o antes, com a regra de branch só main."
    if (-not $ambiente.deployment_branch_policy -or $ambiente.deployment_branch_policy.custom_branch_policies -ne $true) {
        throw "O environment '$Environment' não tem regra de branch própria (Deployment branches: 'Selected branches', só main)."
    }
    $regras = Read-GhJson @("api", "repos/$Repositorio/environments/$Environment/deployment-branch-policies") `
        "não consegui ler a regra de branch do environment '$Environment'."
    $ramos = (@($regras.branch_policies | ForEach-Object { $_.name }) | Sort-Object) -join ","
    if ($ramos -ne "main") { throw "O environment '$Environment' aceita '$ramos'; tem que aceitar só a main." }
    $segredos = Read-GhJson @("secret", "list", "-R", $Repositorio, "--json", "name") "não consegui listar os segredos do repositório."
    $doRepositorio = @($segredos | ForEach-Object { $_.name })
    foreach ($nome in @("SUPABASE_SECRET_KEY", "GEO_ARTEFATO_CHAVE_PRIVADA")) {
        if ($doRepositorio -contains $nome) {
            throw "O segredo $nome ainda está no nível do repositório, que qualquer branch lê. Mova-o para o environment '$Environment' e apague o do repositório."
        }
    }
    Write-Output "Conferido: o environment '$Environment' aceita só a main, e nenhuma das duas chaves está no nível do repositório."
}

if ($SoConferir) {
    Assert-Environment
    return
}
if (-not $Ensaio) { Assert-Environment }

$pasta = Join-Path ([System.IO.Path]::GetTempPath()) ("geo-chave-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $pasta | Out-Null
$casa = ConvertTo-GpgPath $gpg $pasta
$gpgconf = Join-Path (Split-Path $gpg) "gpgconf.exe"
try {
    & $gpg --homedir $casa --batch --pinentry-mode loopback --passphrase= --quick-gen-key "motim-geo-artefato" future-default default never
    if ($LASTEXITCODE -ne 0) { throw "o gpg não gerou o par (código $LASTEXITCODE)." }

    if ($Ensaio) {
        $tamanhos = cmd /c "`"$gpg`" --homedir `"$casa`" --batch --pinentry-mode loopback --passphrase= --armor --export-secret-keys | find /c `"-----`""
        if ([int]$tamanhos -lt 2) { throw "ensaio: o gpg não exportou a privada." }
    }
    # cmd /c passa os bytes do gpg ao gh sem o PowerShell reescrever o texto; a chave não aparece na tela.
    # A privada vai primeiro: se ela falhar, a variável continua com a pública antiga, cuja privada ainda existe. Na
    # ordem inversa, a rodada seguinte cifraria para uma chave cuja privada nunca chegou ao GitHub e se perderia.
    $privada = "`"$gpg`" --homedir `"$casa`" --batch --pinentry-mode loopback --passphrase= --armor --export-secret-keys | `"$gh`" secret set GEO_ARTEFATO_CHAVE_PRIVADA -R $Repositorio --env $Environment"
    $publica = "`"$gpg`" --homedir `"$casa`" --batch --armor --export | `"$gh`" variable set GEO_ARTEFATO_CHAVE_PUBLICA -R $Repositorio"
    if (-not $Ensaio) {
        cmd /c $privada
        if ($LASTEXITCODE -ne 0) { throw "falhou ao gravar o segredo GEO_ARTEFATO_CHAVE_PRIVADA; a variável não foi tocada." }
        cmd /c $publica
        if ($LASTEXITCODE -ne 0) { throw "falhou ao gravar a variável GEO_ARTEFATO_CHAVE_PUBLICA; rode de novo (o segredo é sobrescrito)." }
    }

    $impressao = (& $gpg --homedir $casa --batch --with-colons --list-keys | Select-String '^fpr:' | Select-Object -First 1).ToString().Split(':')[9]
    Write-Output ($(if ($Ensaio) { "Ensaio, nada gravado no GitHub." } else { "Par gravado." }) + " Impressão digital da chave: $impressao")
    Write-Output "Confira: gh variable list -R $Repositorio  e  gh secret list -R $Repositorio --env $Environment"
}
finally {
    if (Test-Path $gpgconf) { & $gpgconf --homedir $casa --kill all }
    Remove-Item -Recurse -Force -Path $pasta -ErrorAction SilentlyContinue
}
