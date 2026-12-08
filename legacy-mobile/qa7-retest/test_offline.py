"""Offline tests only; synthetic input never certifies real rendering or playback."""
import io,tempfile,unittest,zipfile
from PIL import Image,ImageDraw,ImageFont
from driver import events,stage_chain,session_chain,ordered,last_node,pixel
from vision import view,visible,labels,label_centers,map_rendered,card,ship_atlas,ship_point,frame_diff
S='sussus-moogus';root='LegacyBoot:main:mode-dispatch';pid='4911'
def case(mode='story'):
  return [root,('LegacyBoot:story:camera-ready' if mode=='story' else 'LegacyBoot:freeplay:initial-section-ready')]+(['LegacyQA:story-node:week1'] if mode=='story' else [])+stage_chain(mode)
class TestEvidence(unittest.TestCase):
  def test_pid_log_anchors(self):
    a='I/trace   ( 4911): source/funkin/states/StoryMenuState.hx:406: LegacyQA:story-node:week1'
    b=a.replace('4911','5286');self.assertEqual(events('\n'.join([a,'echo '+a,b,a+' fake']),pid),['LegacyQA:story-node:week1'])
  def test_all_qualified(self):
    for m in ('story','freeplay'):self.assertTrue(session_chain(case(m),m))
  def test_no_progress(self):self.assertFalse(session_chain(case()[:-1],'story'));self.assertTrue(session_chain(case()[:-1],'story',False))
  def test_stale_node(self):
    v=case();v.insert(3,'LegacyQA:story-node:root');self.assertFalse(session_chain(v,'story'))
  def test_wrong_order(self):
    v=case();v[-2],v[-1]=v[-1],v[-2];self.assertFalse(session_chain(v,'story'))
  def test_wrong_mode(self):self.assertFalse(session_chain(case('freeplay'),'story'))
  def test_wrong_song(self):self.assertFalse(session_chain([m.replace('story-chart:'+S,'story-chart:sabotage') for m in case()],'story'))
  def test_missing_dispatch(self):self.assertFalse(session_chain(case()[1:],'story'))
  def test_reentry_resets(self):
    v=case()[:-1]+[root,case()[-1]];self.assertFalse(session_chain(v,'story'))
  def test_last_node(self):self.assertEqual(last_node(['LegacyQA:story-node:root','LegacyQA:story-node:week1','LegacyQA:story-node:root']),'root')
  def test_mixed_clock(self):
    v=case('freeplay');v[-1]=case('story')[-1];self.assertFalse(session_chain(v,'freeplay'))
  def test_pixels(self):
    self.assertEqual(pixel((791,431),(960,540)),(593,323));self.assertEqual(pixel((640,455),(960,540)),(480,341))
    self.assertEqual(pixel((792,431),(1600,720)),(990,431));self.assertRaises(ValueError,pixel,(1280,720),(1600,720))
class TestVision(unittest.TestCase):
  def test_blank_and_logo(self):
    a=Image.new('RGB',(1600,720),'black');self.assertFalse(visible(a));self.assertFalse(map_rendered(a));self.assertIsNone(card(a))
    ImageDraw.Draw(a).text((710,208),'MOTORFROG',fill='white');self.assertFalse(visible(a))
  def test_render_change(self):
    a=Image.new('RGB',(400,200),'red');b=a.copy();self.assertFalse(frame_diff(a,b));b.putpixel((9,9),(0,0,0));self.assertTrue(frame_diff(a,b))
  def test_observed_root_labels_real_ocr(self):
    im=Image.new('RGB',(1280,720),'black');d=ImageDraw.Draw(im)
    f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',32)
    d.text((620,384),'STORY MODE',font=f,fill='white');d.text((640,454),'FREEPLAY',font=f,fill='white')
    res=labels(im,'main');self.assertEqual(set(res),{'storymode','freeplay'});self.assertLess(res['storymode'][1],res['freeplay'][1])
    self.assertEqual(labels(Image.new('RGB',im.size),'main'),{})
  def test_warning_labels(self):
    im=Image.new('RGB',(1280,720),'black');d=ImageDraw.Draw(im);f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',34)
    d.text((380,338),'Tap to enable flashing lights',font=f,fill='white');d.text((380,399),'Tap to disable flashing lights',font=f,fill='white')
    self.assertEqual(set(labels(im,'warning')),{'enable','disable'})
  def test_card_location(self):
    im=Image.new('RGB',(1280,720),'black');d=ImageDraw.Draw(im);d.rectangle((70,323,592,421),fill=(38,48,50))
    pt=card(im);self.assertTrue(pt is not None and 320<=pt[1]<=414);self.assertIsNone(card(Image.new('RGB',im.size)))
  def test_ship_match_and_ambiguity(self):
    t=Image.new('L',(210,159),'black');d=ImageDraw.Draw(t);d.polygon([(15,10),(196,80),(18,147),(42,81)],outline=255,width=9);d.rectangle((69,61,125,99),outline=255,width=7)
    sm=t.resize((88,67),Image.Resampling.BILINEAR);im=Image.new('RGB',(1280,720),'black');im.paste(sm,(748,398))
    p=ship_point(im,[t]);self.assertTrue(p and abs(p[0]-792)<4 and abs(p[1]-431)<4)
    im.paste(sm,(338,398));self.assertIsNone(ship_point(im,[t]))
  def test_requires_exact_one_atlas(self):
    b=io.BytesIO()
    with zipfile.ZipFile(b,'w') as z:z.writestr('other.txt','no image')
    self.assertRaises(ValueError,ship_atlas,b)
if __name__=='__main__':unittest.main()
