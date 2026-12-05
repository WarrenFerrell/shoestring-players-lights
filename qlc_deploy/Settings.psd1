@{
    # Relative laptop paths start at the repository root.
    Workspace       = 'Aladdin.qxw'
    Target          = 'lights@shoestring.local'
    RemoteWorkspace = '/home/lights/Aladdin.qxw'
    Service         = 'qlcplus.service'

    # Web reload uses the running QLC+ web interface and does not need sudo.
    WebPort = 9999

    # Set a fixed UTC cutoff (YYYY-MM-DD) or leave it blank to keep the last N days.
    # Run install-pi-backup-cleanup.ps1 after changing these boot cleanup settings.
    BackupDeleteBeforeUtc = ''
    BackupRetentionDays   = 30

    # Set UserService if the unit runs under systemctl --user.
    # For restart-qlcplus.ps1 on a system unit, the default allows sudo to prompt.
    # Enable PolkitServiceControl after installing 49-qlcplus-deploy.rules on the Pi.
    UserService          = $false
    PolkitServiceControl = $false
    SudoNonInteractive   = $false

    # Blank auto-detects a Pi IPv4 address, even over IPv6 SSH. Set it for offline development or to choose a network.
    ArtNetInterface = '192.168.50.205'
    ArtNetUniverse  = 0
}
