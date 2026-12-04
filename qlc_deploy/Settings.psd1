@{
    # Relative laptop paths start at the repository root.
    Workspace       = 'Aladdin.qxw'
    Target          = 'lights@shoestring.local'
    RemoteWorkspace = '/home/lights/Aladdin.qxw'
    Service         = 'qlcplus.service'

    # Use the system service and allow sudo to prompt, like ssh -t.
    UserService        = $false
    SudoNonInteractive = $false

    # Blank uses the Pi's SSH IPv4 address. Set an IPv4 address for offline development.
    ArtNetInterface = ''
    ArtNetUniverse  = 0
}
