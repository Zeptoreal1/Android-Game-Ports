import MobileLaneRouter.MobileLaneContact;

class MobileLaneRouterTest {
  static function main() {
    final r = new MobileLaneRouter();
    var events:Array<String> = [];
    function apply(c:Array<MobileLaneContact>, expected:String) {
      events = [];
      r.update(c, 1280, 720, i -> events.push('+' + i), i -> events.push('-' + i));
      if (events.join(',') != expected) throw 'expected ' + expected + ' got ' + events.join(',');
    }
    apply([{id:1,x:1,y:0}], '+0');
    apply([{id:1,x:319.9,y:719.9}], '');
    apply([{id:1,x:320,y:20},{id:2,x:959,y:480}], '-0,+1,+2');
    apply([{id:1,x:1280,y:12},{id:2,x:959,y:720}], '-1,-2');
    apply([{id:1,x:-1,y:4},{id:2,x:900,y:-1}], '');
    apply([{id:1,x:1279,y:0},{id:2,x:980,y:719}], '+3');
    apply([{id:2,x:980,y:719}], '');
    apply([], '-3');
    Sys.println('8 full-height, boundary, glide, chord and release checks passed');
  }
}
