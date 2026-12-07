import haxe.Json;
import haxe.Unserializer;
import sys.io.File;
class DecodeLimeManifest {
    static function main() {
        var data:Dynamic = Json.parse(Sys.stdin().readAll().toString());
        if (Std.isOfType(data.assets, String) && data.version <= 2)
            data.assets = Unserializer.run(data.assets);
        Sys.println(Json.stringify(data));
    }
}
