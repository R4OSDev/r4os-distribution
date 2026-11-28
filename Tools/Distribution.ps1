# One owner for Windows/Linux profile, image and runner orchestration.
. (Join-Path $PSScriptRoot 'InstallationImage.ps1')
function Invoke-R4Distribution([string]$Program,[string[]]$Arguments) {
 & $Program @Arguments|Out-Host
 if($LASTEXITCODE -ne 0){throw "Distribution command failed ($LASTEXITCODE): $Program"}
}
function Get-R4DistributionContext([string]$Root) {
 $s=Get-InstallationFields (Join-Path $Root 'Settings.R4S');$ws=Get-InstallationPath $Root $s.WORKSPACE_ROOT
 $repos=Get-InstallationPath $Root $s.REPOSITORIES_ROOT;$art=Get-InstallationPath $ws $s.ARTIFACTS_ROOT
 $dev=Get-InstallationPath $ws $s.DEVKIT_ROOT;$suffix=if($IsWindows){'.exe'}else{''}
 $out=Get-InstallationPath $art $s.DISTRIBUTION_OUTPUT_ROOT
 return [ordered]@{root=$Root;workspace=$ws;repositories=$repos;output=$out;input=Get-InstallationPath $art $s.INPUT_ROOT;
  sdk=Get-InstallationPath $repos $s.SDK_ROOT;contract=Get-InstallationPath $repos $s.CONTRACT_ROOT;libraries=Get-InstallationPath $repos $s.LIBRARIES_ROOT;
  private=Get-InstallationPath $art $s.PRIVATE_INJECTION_ROOT;prefix=Join-Path $out 'HostTools';suffix=$suffix;
  zig=Join-Path (Get-InstallationPath $dev $s.ZIG_ROOT) "zig$suffix";qemu=Join-Path (Get-InstallationPath $dev $s.QEMU_ROOT) "qemu-system-x86_64$suffix";
  legal=Join-Path $Root 'Injection/R4OS/LICENSES';logs=Join-Path $out 'Logs'}
}
function Build-R4DistributionTools($Context,[switch]$Tests,[switch]$FontTests,[string]$LegacyFontFixtures='') {
 . (Join-Path $Context.sdk 'Tools/BuildContext.ps1')
 $install=Get-InstallationPath $Context.workspace (Get-InstallationFields (Join-Path $Context.root 'Settings.R4S')).DEVKIT_ROOT
 $sdkContext=Get-R4SdkBuildContext $Context.sdk $Context.contract $Context.libraries $install ([IO.Path]::GetDirectoryName($Context.zig)) -Profile 'r4os-host-tools-v1'
 $Context.zig=$sdkContext.zig
 Assert-R4SdkProjectPins $Context.sdk $Context.root

 . (Join-Path $Context.sdk 'Tools/LocalProject.ps1')
 $buildFile=Get-R4SdkOwnerBuildFile $Context.root $Context.sdk (Join-Path $install '.Cache/ZigOwners')
 $arguments=@('build','--build-file',$buildFile,('-Dr4os-owner-root='+$Context.root),'--prefix',$Context.prefix,'--cache-dir',(Join-Path $Context.output '.Cache/build'),'--global-cache-dir',(Join-Path $Context.output '.Cache/global'),('-Doptimize='+$sdkContext.data.Build.codegen.host.optimize),"--fork=$($Context.contract)","--fork=$($Context.libraries)")
 if($Tests){$arguments+='test'}
 if($FontTests){
  if($Tests){throw 'Select either all distribution tests or focused font tests.'}
  $arguments+=@('font-test','--summary','all')
  if($LegacyFontFixtures){$arguments+='-Dlegacy-font-fixtures='+[IO.Path]::GetFullPath($LegacyFontFixtures,$Context.root)}
 }
 Push-Location -LiteralPath $Context.root
 try{Invoke-R4Distribution $Context.zig $arguments}finally{Pop-Location}
}
function Get-R4DistributionProfile($Context,[string]$Name) {
 if($Name -cnotin @('Slim','Full','Test','Benchmark')){throw 'Profile must be Slim, Full, Test or Benchmark.'}
 $profile=Get-InstallationFields (Join-Path $Context.root "Profiles/$Name.R4S")
 $imageMb=if($Name -ceq 'Benchmark'){'16384'}else{'22528'}
 $systemMb=if($Name -ceq 'Benchmark'){'10240'}else{'16384'}
 if($profile.PROFILE -cne $Name -or $profile.LAYOUT -cne 'r4os-gpt-1' -or $profile.IMAGE_MB -cne $imageMb -or
    $profile.BOOT_MB -cne '128' -or $profile.SYSTEM_MB -cne $systemMb -or $profile.RECOVERY_MB -cne '5120' -or $profile.DATA_SIZE -cne 'rest'){throw "Invalid common layout in $Name profile."}
 return $profile
}
function Get-R4DistributionLegalNames {return @('R4OS-LICENSE.txt','R4OS-NOTICE.txt','THIRD-PARTY-NOTICES.txt','RUST-1.99-LIBRARY-LICENSES.html','Limine-BSD-2-Clause.txt','FreeType-FTL.txt','Inter-OFL.txt','IBM-Plex-OFL.txt','Brotli-MIT.txt','zlib.txt','stb_image-MIT.txt','LITTLECMS-LICENSE.txt','RTL8168-GPL-2.0-only.txt','libdisplay-info-MIT.txt','NVIDIA-570.144-LICENSE.txt','NVIDIA-570.144-HEADERS-LICENSE.txt','NVIDIA-570.144-GSP-BOOT-LICENSE.txt','NVIDIA-570.144-PRAMIN-LICENSE.txt','NVIDIA-570.144-BAR1-LICENSE.txt','NVIDIA-BOOT-DISPLAY-LICENSE.txt','NVIDIA-DISPLAY-CONTEXT-LICENSE.txt','NVIDIA-DISPLAY-COLOR-LICENSE.txt','NVIDIA-DISPLAY-ASSETS-LICENSE.txt','NVIDIA-CONNECTORS-LICENSE.txt','NVIDIA-GSP-LOG-LICENSE.txt','NVIDIA-GSP-RUNTIME-LICENSE.txt','NVGOB.TXT','R4NAK-NOTICES.txt','R4VK-NOTICES.txt','R4GL-NOTICES.txt','NATIVE-MATH-NOTICES.txt','NATIVE-SCAN-NOTICES.txt','R4VIDEO-NOTICES.txt','FFmpeg-LGPL-2.1.txt','R4ENC-NOTICES.txt','OpenH264-BSD-2-Clause.txt','AMD-FIRMWARE-LICENSE.txt','AMD-FIRMWARE-WHENCE.txt','AMDGPU-SOURCE-NOTICES.txt','R4AMD-NOTICES.txt','R4ACO-NOTICES.txt','uACPI-MIT.txt','UNICODE-DATA-NOTICES.txt','FONT8X8-PUBLIC-DOMAIN.txt')}
function Get-R4DistributionLegalHashes($Context) {
 $hashes=@{}
 foreach($pair in @(@('LICENSE','R4OS-LICENSE.txt'),@('NOTICE','R4OS-NOTICE.txt'))){
  $expected=(Get-FileHash -LiteralPath (Join-Path $Context.root $pair[0]) -Algorithm SHA256).Hash
  $source=(Get-FileHash -LiteralPath (Join-Path $Context.legal $pair[1]) -Algorithm SHA256).Hash
  if($expected -cne $source){throw 'Repository/image legal text differs.'}
  $hashes[$pair[1]]=$expected
 }
 return $hashes
}
function Test-R4DistributionLegal($Context,[string]$Plan='',[string]$Staged='',[hashtable]$SourceHashes) {
 if(!$PSBoundParameters.ContainsKey('SourceHashes')){$SourceHashes=Get-R4DistributionLegalHashes $Context}
 $text=if($Plan){Get-Content -Raw -LiteralPath $Plan}else{''}
 foreach($name in Get-R4DistributionLegalNames){
  if(!(Test-Path -LiteralPath (Join-Path $Context.legal $name) -PathType Leaf)){throw "Missing legal source: $name"}
  if($Plan -and !$text.Contains('/R4OS/LICENSES/'+$name)){throw "Image plan omits legal file: $name"}
  if($Staged){
   $path=Join-Path $Staged $name
   if(!(Test-Path -LiteralPath $path -PathType Leaf)){throw "Missing staged legal file: $name"}
   if($SourceHashes.ContainsKey($name) -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $SourceHashes[$name]){throw "Staged legal text differs: $name"}
  }
 }
}
function Copy-R4DistributionLegal($Context,[string]$Output) {
 $hashes=Get-R4DistributionLegalHashes $Context
 Test-R4DistributionLegal $Context -SourceHashes $hashes
 $destination=Join-Path $Output 'Legal';[IO.Directory]::CreateDirectory($destination)|Out-Null
 Copy-Item -Path (Join-Path $Context.legal '*') -Destination $destination -Force
 Test-R4DistributionLegal $Context -Staged $destination -SourceHashes $hashes
}
function Set-R4DistributionBootDriverConfig([string]$Plan) {
 # Resolve the effective config after all overlays. Optional GPU packages
 # must not leave mandatory DRIVER entries for files absent from this image.
 $lines=[IO.File]::ReadAllLines($Plan)
 $targets=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $configIndex=-1;$source=''
 for($i=0;$i -lt $lines.Length;$i++){
  if($lines[$i] -notmatch '^(.*):(/[^:]*)$'){continue}
  [void]$targets.Add($Matches[2])
  if($Matches[2] -ieq '/CONFIG.R4S'){$configIndex=$i;$source=$Matches[1]}
 }
 if($configIndex -lt 0){throw 'Image plan has no CONFIG.R4S.'}
 $config=[IO.File]::ReadAllLines($source)
 $filtered=@(foreach($line in $config){
  if($line -match '^\s*DRIVER\s*=\s*(AMDGPU|NVIDIA)\s*$' -and !$targets.Contains('/R4OS/DRIVERS/'+$Matches[1]+'.R4D')){continue}
  $line
 })
 if($filtered.Count -eq $config.Length){return}
 $generated=Join-Path (Split-Path -Parent $Plan) 'CONFIG.R4S'
 [IO.File]::WriteAllLines($generated,[string[]]$filtered,[Text.UTF8Encoding]::new($true))
 $lines[$configIndex]=$generated.Replace('\','/')+':/CONFIG.R4S'
 [IO.File]::WriteAllLines($Plan,$lines,[Text.UTF8Encoding]::new($false))
}
function New-R4DistributionPlan($Context,[string]$Name,[string]$Variant='',[string]$GraphicsVendor='') {
 $profile=Get-R4DistributionProfile $Context $Name
 if($Variant -and ($Name -cne 'Test' -or $Variant -cne 'browser')){throw "Unknown $Name image variant: $Variant"}
 # The root owner produces MODULES.JSON and component includes for exactly
 # this profile before the Distribution owner applies its overlays.
 $prepare=@('-NoProfile','-File',(Join-Path $Context.workspace 'Tools/BuildWorkspace.ps1'),'-Action','plan','-Profile',$Name)
 if($Variant -ceq 'browser'){$prepare+='-BrowserTest'}
 Invoke-R4Distribution 'pwsh' $prepare
 if($GraphicsVendor){
  . (Join-Path $PSScriptRoot 'GraphicsImageSelection.ps1')
  Add-R4GraphicsImageSelection $Context $Name $GraphicsVendor $profile.COMPONENT_PLAN
 }
 Test-R4DistributionLegal $Context
 $videoSources=Join-Path $Context.output 'SourcePackages/R4VIDEO'
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $Context.libraries 'R4VIDEO/Tools/PackageSources.ps1'),'-OutputDirectory',$videoSources)
 $tool=Join-Path $Context.prefix "bin/image-plan$($Context.suffix)"
 if(!(Test-Path $tool)){Build-R4DistributionTools $Context}
 $out=Join-Path $Context.output "Profiles/$Name";[IO.Directory]::CreateDirectory($out)|Out-Null
 $list=Join-Path $out 'image-adds.txt'
 $arguments=@('--output',$list,'--plan',(Join-Path $Context.input $profile.COMMON_PLAN),'--plan',(Join-Path $Context.input $profile.COMPONENT_PLAN))
 $sourcePlan=Join-Path $out 'video-sources.plan'
 $sourceEntries=@(
  ((Join-Path $videoSources 'R4VIDEO-SOURCE.tar.gz').Replace('\','/')+':/R4OS/SOURCES/R4VIDEO/SOURCE.TGZ'),
  ((Join-Path $videoSources 'R4VIDEO-SOURCE.json').Replace('\','/')+':/R4OS/SOURCES/R4VIDEO/MANIFEST')
 )
 [IO.File]::WriteAllLines($sourcePlan,$sourceEntries,[Text.UTF8Encoding]::new($false))
 $arguments+=@('--plan',$sourcePlan)
 foreach($tree in @(@('sdk','Shared/C/include','Include/C'),@('sdk','Shared/C/src','Startup/C'),@('sdk','r4os/linker','Linker'),@('sdk','Templates','Templates'),@('sdk','BuildProfiles','BuildProfiles'),@('sdk','Toolchains','Toolchains'),
   @('contract','Generated/SDK/C/include','Include/C'),@('contract','Generated/Generation2/C/include','Include/C'),
   @('contract','ABI','Contract/ABI'),@('contract','API','Contract/API'),@('contract','Generated','Contract/Generated'),@('contract','Module','Contract/Module'))){
  $arguments+=@('--tree',((Join-Path $Context[$tree[0]] $tree[1])+'|/R4OS/SDK/'+$tree[2]))
 }
 $arguments+=@('--overlay',(Join-Path $Context.root 'Injection'))
 if($profile.BENCHMARK_OVERLAY -ceq '1'){$arguments+=@('--overlay',(Join-Path $Context.root 'BenchmarkInjection'))}
 else{
  if($profile.TEST_OVERLAY -ceq '1'){$arguments+=@('--overlay',(Join-Path $Context.root 'TestInjection'))}
  if($Variant -ceq 'browser'){$arguments+=@('--overlay',(Join-Path $Context.root 'BrowserTestInjection'))}
  $arguments+=@('--optional-overlay',(Join-Path $Context.output 'Injection'))
  if([Environment]::GetEnvironmentVariable('R4OS_PUBLIC_IMAGE') -cne '1'){$arguments+=@('--optional-overlay',$Context.private)}
 }
 Push-Location -LiteralPath $Context.root
 try{Invoke-R4Distribution $tool $arguments}finally{Pop-Location}
 Set-R4DistributionBootDriverConfig $list
 Test-R4DistributionLegal $Context -Plan $list
 $planText=Get-Content -Raw -LiteralPath $list
 foreach($name in @('SOURCE.TGZ','MANIFEST')){
  if(!$planText.Contains('/R4OS/SOURCES/R4VIDEO/'+$name)){throw "Image plan omits R4VIDEO corresponding sources: $name"}
 }
 return $list
}
function Test-R4DistributionImage($Context,[string]$Name) {
 $null=Get-R4DistributionProfile $Context $Name;$out=Join-Path $Context.output "Profiles/$Name"
 Test-R4DistributionLegal $Context -Plan (Join-Path $out 'image-adds.txt') -Staged (Join-Path $out 'Legal')
 . (Join-Path $PSScriptRoot 'InstallationImage.Check.ps1')
 $null=Test-R4OSInstallationImage -Image (Join-Path $out 'disk.img')
 Invoke-R4Distribution (Join-Path $Context.prefix "bin/ntfsverify$($Context.suffix)") @((Join-Path $out 'disk.img'))
}
function Assert-R4DistributionQemu($Context) {
 . (Join-Path $Context.sdk 'Tools/BuildContext.ps1')
 Assert-R4SdkBootTools -SdkRoot $Context.sdk -Qemu $Context.qemu
}
function Start-R4DistributionInteractive($Context,[string]$Name,[string]$Adapter,[string]$Mode) {
 Assert-R4DistributionQemu $Context
 $null=Get-R4DistributionProfile $Context $Name
 if(!$Adapter){$Adapter='VirtioNet'}
 if($Mode -ceq 'SshDebug' -and $Name -cne 'Full'){throw 'Normal SSH debugging requires the Full profile.'}
 [IO.Directory]::CreateDirectory($Context.logs)|Out-Null
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $PSScriptRoot 'Invoke-Qemu.ps1'),'-Mode',$Mode,'-QemuPath',$Context.qemu,'-ConfigPath',(Join-Path $Context.root 'QEMU/standard.conf'),
  '-WorkingDirectory',(Join-Path $Context.output "Profiles/$Name"),'-SerialLogPath',(Join-Path $Context.logs 'qemu-ssh-debug.log'),'-NetworkAdapter',$Adapter)
}
function New-R4QuickSource($Context) {
 # Kernel invariants run before the shell; privileged TCP work belongs to
 # the existing explicit Spectra check in a minimal standalone terminal.
 $canonical=Join-Path $Context.output 'Profiles/Test'
 $kernel=Get-Content -Raw -LiteralPath (Join-Path $Context.root '../Core/Kernel/zig-out/bin/r4os.build.json')|ConvertFrom-Json -AsHashtable
 $image=Get-Content -Raw -LiteralPath (Join-Path $canonical 'image.json')|ConvertFrom-Json -AsHashtable
 if($image.structure.bootHashes['boot/r4os.elf'] -cne $kernel.sha256){throw 'Rebuild the Test image before Quick; its BOOT kernel is stale.'}
 $quick=Join-Path $Context.output 'Diagnostics/Quick'
 $inputs=Join-Path $quick 'Inputs';[IO.Directory]::CreateDirectory($inputs)|Out-Null
 $config=[IO.File]::ReadAllText((Join-Path $Context.root 'TestInjection/CONFIG.R4S'))
 $config=[regex]::Replace($config,'(?m)^SHELL=.*$','SHELL=/R4OS/SOFTWARE/TERMINAL/TERMINAL.R4X')
 $config=[regex]::Replace($config,'(?m)^SHELL_ARGS=.*$','SHELL_ARGS=')
 $config=[regex]::Replace($config,'(?m)^OPTION SMP selftest=.*$','OPTION SMP selftest=yes')
 $configPath=Join-Path $inputs 'CONFIG.R4S'
 [IO.File]::WriteAllText($configPath,$config,[Text.UTF8Encoding]::new($true))
 $autoexec=Join-Path $inputs 'AUTOEXEC.BAT'
 [IO.File]::WriteAllLines($autoexec,@('@ECHO OFF','SET TEMP=C:\TEMP',
  'C:\R4OS\SOFTWARE\TERMINAL\SERVMAN.R4X BOOT','ECHO [QUICKCHECK] BEGIN',
  'C:\R4OS\SOFTWARE\TERMINAL\DIAG\SPECTRA.R4X CHECK NETWORK LIMIT','SET',
  'ECHO [QUICKCHECK] END','ECHO [QUICKPROBE] result=DONE','POWEROFF'),[Text.UTF8Encoding]::new($false))
 $entries=[Collections.Generic.List[string]]::new()
 foreach($line in [IO.File]::ReadLines((Join-Path $canonical 'image-adds.txt'))){
  $split=$line.LastIndexOf(':/');if($split -lt 0){throw 'Invalid Test image input'}
  $file=$line.Substring(0,$split);$target=$line.Substring($split+1)
  if($target -ieq '/CONFIG.R4S'){$file=$configPath}
  if($target -ieq '/AUTOEXEC.BAT'){$file=$autoexec}
  $entries.Add($file+':'+$target)
 }
 $plan=Join-Path $inputs 'image-adds.txt'
 [IO.File]::WriteAllLines($plan,$entries,[Text.UTF8Encoding]::new($false))
 $source=Join-Path $quick 'Source'
 $null=New-R4OSInstallationImage -Root $Context.root -Profile Test -InputList $plan -OutputRoot $source -ToolsReady
 $record=Get-Content -Raw -LiteralPath (Join-Path $source 'image.json')|ConvertFrom-Json -AsHashtable
 if($record.structure.bootHashes['boot/r4os.elf'] -cne $kernel.sha256){throw 'Quick BOOT kernel differs from its validated artifact.'}
 return $source
}
function Start-R4DistributionHeadless($Context,[string]$Name,[string]$Variant) {
 Assert-R4DistributionQemu $Context
 $profile=Get-R4DistributionProfile $Context $Name
 if($Name -cne 'Test' -or $profile.TEST_OVERLAY -cne '1' -or $Variant -cnotin @('','browser','smp4','clock4','smpfail4','standard4','reference4')){throw 'Headless acceptance requires Test and four vCPUs.'}
 if($Variant -cin @('','smp4','standard4','reference4')){
  . (Join-Path $PSScriptRoot 'SpectraStandard.ps1')
  $null=Start-R4SpectraStandard $Context -SelfReference:($Variant -ceq 'reference4')
  if($Variant -cin @('standard4','reference4')){return}
 }
 . (Join-Path $PSScriptRoot 'Qemu-Media.ps1')
 . (Join-Path $PSScriptRoot 'Test-Retention.ps1')
 $run=$null
 try {
 $source=if($Variant -ceq 'clock4'){New-R4QuickSource $Context}else{Join-Path $Context.output 'Profiles/Test'}
 $run=New-R4QemuMedia -SourceRoot $source -Mode Fresh -Name ('headless-'+$(if($Variant){$Variant}else{'standard'}))
 # The existing Test-profile NVMEIRQ probe requires a real virtual controller
 # and namespace. Keep its disposable zero-filled media in this fresh run;
 # the standard interactive configuration remains the SATA boot profile.
 $nvmePath=Join-Path $run 'nvme-irq.img'
 $nvmeFile=[IO.File]::Open($nvmePath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{
  $nvmeFile.Lock(0,[Math]::Max([long]1,$nvmeFile.Length))
  $nvmeFile.SetLength(0);$nvmeFile.SetLength(16MB);$nvmeFile.Flush($true)
 }finally{$nvmeFile.Dispose()}
 # Managed C:/D: are NTFS. Existing FAT-specific cache cases need their own
 # disposable volume; never use the internal boot/recovery partitions as fixtures.
 $fatPath=''
 if($Variant -cne 'clock4'){
  $fatPath=Join-Path $run 'fat32-test.img'
  $fatMarker=Join-Path $run 'FATTEST.R4S'
  [IO.File]::WriteAllText($fatMarker,"R4OS_FAT_FIXTURE=PRIVATE_TEST`n",[Text.UTF8Encoding]::new($false))
  Invoke-R4Distribution (Join-Path $Context.prefix ('bin/imagecreater'+$Context.suffix)) @('--output',$fatPath,'--size','64','--add',($fatMarker+':/TEMP/FATTEST.R4S'))
 }
 [IO.Directory]::CreateDirectory($Context.logs)|Out-Null
 $log=Join-Path $Context.logs "qemu-test-$Variant.log";$errors=Join-Path $Context.logs "qemu-test-$Variant.err"
 foreach($path in @($log,$errors)){if(Test-Path $path){Remove-Item -LiteralPath $path -Force}}
 $values=@{R4OS_QEMU_EXE=$Context.qemu;R4OS_QEMU_CONFIG=Join-Path $Context.root 'QEMU/standard.conf';R4OS_QEMU_LOG=$log;R4OS_QEMU_ERROR_LOG=$errors;R4OS_QEMU_WORKING_DIRECTORY=$run;R4OS_QEMU_CPUS='4';
  R4OS_QEMU_NVME_TEST_DISK=$nvmePath;R4OS_QEMU_FAT_TEST_DISK=$fatPath;R4OS_QEMU_STOP_MARKER=$(if($Variant -ceq 'clock4'){'[QUICKPROBE] result=DONE'}else{''});QEMU_TEST_TIMEOUT_SECONDS=$(if($env:QEMU_TEST_TIMEOUT_SECONDS){$env:QEMU_TEST_TIMEOUT_SECONDS}elseif($Variant -ceq 'clock4'){'60'}else{'1200'})}
 $saved=@{};foreach($key in $values.Keys){$saved[$key]=[Environment]::GetEnvironmentVariable($key);[Environment]::SetEnvironmentVariable($key,[string]$values[$key])}
 try{& pwsh -NoProfile -File (Join-Path $Context.root 'Tests/Invoke-QemuHeadless.ps1');$code=$LASTEXITCODE}
 finally{foreach($key in $saved.Keys){[Environment]::SetEnvironmentVariable($key,$saved[$key])}}
 $arguments=@('-NoProfile','-File',(Join-Path $Context.root 'Tests/Test-QemuApiMarkers.ps1'),'-LogPath',$log,'-ErrorPath',$errors,'-QemuExitCode',[string]$code,'-SmpCpuCount','4')
 if($Variant -ceq 'clock4'){$arguments+='-ClockSmoke'}
 if($Variant -cne 'clock4'){$arguments+=@('-SubsystemImagePath',(Join-Path $run 'disk.img'),'-SubsystemImageMetadataPath',(Join-Path $source 'image.json'))}
 if($Variant -ceq 'browser'){$arguments+='-Browser'}
 if($Variant -ceq 'smpfail4'){$arguments+=@('-SmpFailedCount','1')}
 Invoke-R4Distribution 'pwsh' $arguments
 foreach($path in @($log,$errors)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
 } finally {
  if($run){Remove-R4TestDirectory $Context.workspace $run}
  if($Variant -ceq 'clock4'){Remove-R4TestDirectory $Context.workspace (Join-Path $Context.output 'Diagnostics/Quick')}
 }
}
function Start-R4DistributionBenchmark($Context,[string]$Name,[string]$Suite,[string]$Version,[string]$Cache,[int]$Count,[string]$Environment) {
 Assert-R4DistributionQemu $Context
 $profile=Get-R4DistributionProfile $Context $Name
 if($Name -cne 'Benchmark' -or $profile.BENCHMARK_OVERLAY -cne '1'){throw 'Benchmark requires its explicit profile.'}
 $values=@{R4OS_BENCHMARK_QEMU_EXE=$Context.qemu;R4OS_BENCHMARK_QEMU_CONFIG=Join-Path $Context.root 'QEMU/benchmark.conf';R4OS_BENCHMARK_IMAGE_CREATOR=Join-Path $Context.prefix "bin/imagecreater$($Context.suffix)";
  R4OS_BENCHMARK_PROFILE_OUTPUT=Join-Path $Context.output 'Profiles/Benchmark';R4OS_BENCHMARK_RUN_OUTPUT=Join-Path $Context.output 'Profiles/Benchmark/Runs/current';R4OS_BENCHMARK_RELEASE_VERSION_FILE=Join-Path $Context.root 'Injection/R4OS/CONFIG/VERSION.R4S'}
 $saved=@{};foreach($key in $values.Keys){$saved[$key]=[Environment]::GetEnvironmentVariable($key);[Environment]::SetEnvironmentVariable($key,[string]$values[$key])}
 try{Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $Context.root 'Tests/Invoke-QemuBenchmark.ps1'),'-Suite',$Suite,'-WorkloadVersion',$Version,'-CacheState',$Cache,'-Repetitions',[string]$Count,'-EnvironmentId',$Environment)}
 finally{foreach($key in $saved.Keys){[Environment]::SetEnvironmentVariable($key,$saved[$key])}}
}
function Test-R4Distribution($Context) {
 Test-R4DistributionBootDriverConfig $Context
 foreach($name in @('Slim','Full','Test','Benchmark')){$null=Get-R4DistributionProfile $Context $name}
 Test-R4DistributionLegal $Context
 $tool=Join-Path $Context.prefix "bin/image-plan$($Context.suffix)"
 Push-Location -LiteralPath $Context.root
 try{
  foreach($name in @('Slim','Full','Test','Benchmark')){
   $component=if($name -ceq 'Benchmark'){'Test'}else{$name}
   $arguments=@('--check','--output',"Tests/Expected/$name.plan",'--plan','Tests/Fixtures/Plans/Common.plan','--plan',"Tests/Fixtures/Plans/$component.plan",'--tree','Tests/Fixtures/Tree|/R4OS/SDK','--overlay','Tests/Fixtures/Injection')
   if($name -in @('Test','Benchmark')){$arguments+=@('--overlay',"Tests/Fixtures/$($name)Injection")}
   Invoke-R4Distribution $tool $arguments
  }
  & $tool --check --output Tests/Expected/Full.plan --plan Tests/Fixtures/Plans/Common.plan --plan Tests/Fixtures/Plans/Collision.plan --tree 'Tests/Fixtures/Tree|/R4OS/SDK' --overlay Tests/Fixtures/Injection 2>$null
  if($LASTEXITCODE -eq 0){throw 'Duplicate image-plan target accepted.'}
 }finally{Pop-Location}
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $PSScriptRoot 'Invoke-Qemu.ps1'),'-SelfTest','-QemuPath',$Context.qemu)
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $Context.root 'Tests/Invoke-QemuBenchmark.ps1'),'-SelfTest')
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $PSScriptRoot 'BenchmarkHistory.ps1'),'-Action','selftest')
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $Context.root 'Tests/Test-QemuApiMarkers.ps1'),'-SelfTest')
 Invoke-R4Distribution 'pwsh' @('-NoProfile','-File',(Join-Path $PSScriptRoot 'Release.ps1'),'-Action','SelfTest')
 Write-Host 'Distribution profiles, common image plans and runner checks PASS.'
}
function Test-R4DistributionBootDriverConfig($Context) {
 $work=Join-Path $Context.workspace ('Temp/DistributionBootConfig/'+[Guid]::NewGuid().ToString('N'))
 [IO.Directory]::CreateDirectory($work)|Out-Null
 try{
  $source=Join-Path $work 'overlay.R4S';$plan=Join-Path $work 'image-adds.txt'
  $config=@('GRAPHICS=AUTO','DRIVER=DISPBLIT','DRIVER=AMDGPU','OPTION AMDGPU mode=passive','DRIVER=NVIDIA','OPTION NVIDIA mode=auto','SHELL=/CUSTOM.R4X')
  [IO.File]::WriteAllLines($source,$config,[Text.UTF8Encoding]::new($true))
  foreach($drivers in @(@('NVIDIA'),@('AMDGPU','NVIDIA'),@('AMDGPU'),@())){
   $entries=@($source+':/CONFIG.R4S')+@($drivers|ForEach-Object {($source+':/R4OS/DRIVERS/'+$_+'.R4D')})
   [IO.File]::WriteAllLines($plan,[string[]]$entries,[Text.UTF8Encoding]::new($false))
   Set-R4DistributionBootDriverConfig $plan
   $mapped=@([IO.File]::ReadAllLines($plan)|Where-Object {$_ -match ':/CONFIG.R4S$'})
   if($mapped.Count -ne 1){throw 'Config mapping was lost or duplicated.'}
   $effective=[IO.File]::ReadAllLines($mapped[0].Substring(0,$mapped[0].LastIndexOf(':')))
   foreach($driver in @('AMDGPU','NVIDIA')){
    if(($effective -contains "DRIVER=$driver") -ne ($drivers -contains $driver)){throw "Optional $driver boot admission differs from image contents."}
   }
   foreach($line in @('DRIVER=DISPBLIT','SHELL=/CUSTOM.R4X','OPTION AMDGPU mode=passive')){if($effective -notcontains $line){throw 'Boot filtering changed unrelated overlay policy.'}}
   if(([IO.File]::ReadAllLines($source) -join "`n") -cne ($config -join "`n")){throw 'Boot filtering modified its source overlay.'}
  }
  Write-Host 'Distribution optional GPU boot configuration PASS.'
 }finally{Remove-Item -LiteralPath $work -Recurse -Force}
}
