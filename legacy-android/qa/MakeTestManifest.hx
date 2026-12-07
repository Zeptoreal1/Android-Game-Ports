class MakeTestManifest {
    static function main() {
        var data:Dynamic = haxe.Json.parse(Sys.stdin().readAll().toString());
        data.version = 2;
        data.assets = haxe.Serializer.run(data.assets);
        Sys.println(haxe.Json.stringify(data));
    }
}
