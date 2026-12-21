import PeatCLI

@main
struct PeatCLIExecutable {
    static func main() async {
        await PeatCommand.main()
    }
}
