using LSLib.LS;
using LSLib.LS.Enums;

if (args.Length < 2)
{
    Console.Error.WriteLine("Usage:");
    Console.Error.WriteLine("  PakBuilder convert-loca <input.loca.xml> <output.loca>");
    Console.Error.WriteLine("  PakBuilder create-package <source-dir> <output.pak>");
    Console.Error.WriteLine("  PakBuilder list-package <input.pak>");
    return 1;
}

var action = args[0];
switch (action)
{
    case "convert-loca":
    {
        if (args.Length != 3) return 1;
        var resource = LocaUtils.Load(args[1], LocaFormat.Xml);
        LocaUtils.Save(resource, args[2], LocaFormat.Loca);
        Console.WriteLine($"Converted {args[1]} -> {args[2]} ({resource.Entries.Count} entries)");
        return 0;
    }
    case "create-package":
    {
        if (args.Length != 3) return 1;
        var build = new PackageBuildData
        {
            Version = PackageVersion.V18,
            Compression = CompressionMethod.LZ4,
            CompressionLevel = LSCompressionLevel.Default,
            Priority = 0,
            Flags = 0
        };
        var packager = new Packager();
        packager.CreatePackage(args[2], args[1], build).GetAwaiter().GetResult();
        Console.WriteLine($"Created BG3 LSPK v18 package: {args[2]}");
        return 0;
    }
    case "list-package":
    {
        var reader = new PackageReader();
        using var package = reader.Read(args[1]);
        Console.WriteLine($"Package version: {package.Version}, files: {package.Files.Count}");
        foreach (var file in package.Files)
        {
            Console.WriteLine($"  {file.Name} ({file.Size()} bytes)");
        }
        return 0;
    }
    default:
        Console.Error.WriteLine($"Unknown action: {action}");
        return 1;
}
