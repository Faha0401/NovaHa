extends RefCounted
##
## External links used by the Title Screen buttons (GitHub / Discord).
##
## GitHub: fixed to the project repository.
##
## Discord: create an invite link for YOUR OWN server that never expires and
## paste it into DISCORD_INVITE_URL below, e.g.
##     const DISCORD_INVITE_URL := "https://discord.gg/abc1234"
## Where to get it: Discord -> Server Settings -> Invite People ->
## "Edit invite link" -> Expire after: Never -> Copy. Any invite code works
## too ("https://discord.gg/<code>"). While the constant is empty the Discord
## icon button is still shown, but pressing it only flashes a "COMING SOON"
## toast (title_screen.gd). A server invite opens in a new browser tab on
## Web (desktop and Web both go through OS.shell_open).
##

const GITHUB_URL := "https://github.com/Faha0401/NovaHa"
const DISCORD_INVITE_URL := ""


static func open_github() -> void:
	if GITHUB_URL != "":
		OS.shell_open(GITHUB_URL)


static func open_discord() -> void:
	if DISCORD_INVITE_URL != "":
		OS.shell_open(DISCORD_INVITE_URL)
