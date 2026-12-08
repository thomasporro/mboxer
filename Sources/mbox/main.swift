import Foundation
import MboxCLI
import MboxCore

let argv = Array(CommandLine.arguments.dropFirst())
if argv.first == ImageTextHelper.command { exit(ImageTextHelper.serve(Array(argv.dropFirst()))) }   // the app's text-in-photos helper (S-148)
exit(CLI.main(argv))
