/// The option types of an application's command.
/// Something the command does, with options of its own (`CommandOption`'s
/// `options`). A command's options are all subcommands and groups of them, or
/// none of them, and a command with subcommands is used through one of them
/// (`CommandUse`'s `subcommand`).
pub const subcommand = 1

/// Subcommands that go together (`CommandOption`'s `options`), one level
/// deep: a group holds only subcommands.
pub const subcommand_group = 2

pub const string = 3

pub const integer = 4

pub const boolean = 5

pub const user = 6

pub const room = 7

pub const role = 8

pub const mentionable = 9

pub const number = 10
