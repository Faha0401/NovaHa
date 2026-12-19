extends RefCounted
##
## External links used by the Title Screen buttons (GitHub / Discord).
##
## GitHub: fixed to the project repository.
##
## Discord: paste ANY link here (the button opens it with OS.shell_open).
## E.g. the owner's profile:
##     const DISCORD_INVITE_URL := "https://discord.com/users/<user_id>"
## or a never-expiring server invite ("https://discord.gg/<code>").
## While the constant is empty the Discord icon button is still shown, but
## pressing it only flashes a "COMING SOON" toast (title_screen.gd). On Web
## the link opens in a new browser tab.
##

const GITHUB_URL := "https://github.com/Faha0401/NovaHa"
const DISCORD_INVITE_URL := "https://discord.com/users/856098851618291712"


static func open_github() -> void:
	if GITHUB_URL != "":
		OS.shell_open(GITHUB_URL)


static func open_discord() -> void:
	if DISCORD_INVITE_URL != "":
		OS.shell_open(DISCORD_INVITE_URL)
