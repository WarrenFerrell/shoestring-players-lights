@{
    # Relative laptop paths start at the repository root.
    Workspace       = 'Aladdin.qxw'
    Target          = 'lights@shoestring.local'
    RemoteWorkspace = '/home/lights/Aladdin.qxw'
    Service         = 'qlcplus.service'

    # Use the system service and allow sudo to prompt, like ssh -t.
    UserService        = $false
    SudoNonInteractive = $false

    # Blank auto-detects a Pi IPv4 address, even over IPv6 SSH. Set it for offline development or to choose a network.
    ArtNetInterface = '192.168.50.205'
    ArtNetUniverse  = 0
}
