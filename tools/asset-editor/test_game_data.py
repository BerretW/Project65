import json
from pathlib import Path
import subprocess
import sys
import shutil
import tempfile
import unittest

from PIL import Image
from assets import Asset, Meta, Project, Source
from game_data import (Animation, make_mask, new_map, map_set, stamp_meta, render_map, render_mask,
                       frame_image, game_exports, mask_bytes)
from project_io import export_bundle, load_project, save_project

HERE=Path(__file__).resolve().parent


def sample():
    tile=Image.new("RGBA",(16,8))
    tile.putpixel((0,0),(255,0,0,255))
    sprite=Image.new("RGBA",(16,16))
    sprite.putpixel((15,0),(0,255,0,255))
    p=Project([Source("tiles","tile",tile),Source("sprites","sprite",sprite)],
              [Asset("wall",0,0,0,0),Asset("blank",0,1,0,0),Asset("ship",1,0,0,0)])
    p.metas=[Meta("block","tile",2,1,["wall",None]),Meta("fleet","sprite",1,1,["ship"])]
    p.palettes[3][1]=(0,0,7)
    return p


class GameTests(unittest.TestCase):
    def test_map_animation_mask_native_export(self):
        p=sample();m=new_map("level",3,2);p.tilemaps=[m]
        map_set(m,0,0,"wall",3);stamp_meta(p,m,p.metas[0],1,1)
        m.collision[4]=129
        p.animations=[Animation("walk","sprite",True,[["ship",6],["ship",257]]),
                      Animation("group","metasprite",False,[["fleet",2]])]
        p.masks=[make_mask(p,"hit",p.assets[2])]
        self.assertEqual(json.loads(p.dumps())["version"],2)
        p=Project.loads(p.dumps())
        self.assertEqual(render_map(p,p.tilemaps[0]).getpixel((0,0)),(0,0,255,255))
        self.assertEqual(render_map(p,p.tilemaps[0]).getpixel((8,0))[3],0)
        self.assertEqual(frame_image(p,p.animations[1],0).size,(16,16))
        self.assertEqual(render_mask(p,p.masks[0]).size,(16,16))
        data={name:buf for name,_,buf,_ in game_exports(p)}
        self.assertEqual(len(data["map_level.bin"]),8192)
        self.assertEqual(data["map_level.bin"][:8],bytes([0,3,1,0,1,0,1,0]))
        self.assertEqual(data["map_level.bin"][130:132],bytes([0,0]))
        self.assertEqual(len(data["map_collision_level.bin"]),4096)
        self.assertEqual(data["map_collision_level.bin"][65],129)
        self.assertEqual(data["anim_walk.bin"],bytes([1,1,2,0,0,0,6,0,0,0,0,1,1]))
        self.assertEqual(data["anim_group.bin"],bytes([3,0,1,1,0,255,2,0]))
        self.assertEqual(data["mask_hit.bin"][:2],b"\x00\x01")
        self.assertEqual(len(data["mask_hit.bin"]),32)
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);export_bundle(p,root)
            self.assertEqual((root/"map_level.bin").read_bytes(),data["map_level.bin"])
            manifest=json.loads((root/"manifest.json").read_text())
            self.assertEqual(len(manifest["game_files"]),5)
            self.assertIn("p65_palette_3:",p.export())
            if shutil.which("ca65") and shutil.which("ld65"):
                (root/"test.s").write_text('.segment "RODATA"\n.include "assets.inc65"\n')
                subprocess.run(["ca65","test.s","-o","test.o"],cwd=root,check=True)
                (root/"test.cfg").write_text('MEMORY { ROM: start=$0000, size=$10000, file=%O; }\nSEGMENTS { RODATA: load=ROM, type=ro; }\n')
                subprocess.run(["ld65","-C","test.cfg","test.o","-o","test.bin"],cwd=root,check=True)
                raw=(root/"test.bin").read_bytes()
                self.assertIn(data["map_level.bin"],raw)
                self.assertIn(data["anim_group.bin"],raw)

    def test_validation(self):
        p=sample();p.tilemaps=[new_map("m",2,2)]
        p.tilemaps[0].cells[0]="ship"
        with self.assertRaises(ValueError):p.validate()
        p.tilemaps[0].cells[0]=None
        p.assets.pop(1)
        p.validate()
        with self.assertRaisesRegex(ValueError,"transparent"):p.export()
        p=sample();p.animations=[Animation("bad","tile",True,[["ship",1]])]
        with self.assertRaises(ValueError):p.validate()
        p.animations=[];p.masks=[make_mask(p,"hit",p.assets[0])]
        p.masks[0].pixels[0]=2
        with self.assertRaises(ValueError):p.validate()

    def test_cli_batch_and_reference_protection(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);path=root/"project.json";save_project(sample(),path,create=True)
            def cli(*args,ok=True):
                result=subprocess.run([sys.executable,str(HERE/"cli.py"),"-p",str(path),*map(str,args)],
                                      text=True,capture_output=True)
                self.assertEqual(result.returncode==0,ok,result.stderr)
                return result
            batch=root/"batch.json"
            batch.write_text(json.dumps([
                ["map-create","level","3","2"],["map-stamp","level","1","1","block"],
                ["map-collision","level","1","1","7"],["anim-create","run","sprite","ship","6"],
                ["anim-add","run","ship","8"],["mask-create","hit","ship"],["mask-set","hit","0","0","1"],
                ["anim-create","fleet_anim","metasprite","fleet","5"],["rename","ship","hero"],
                ["meta-rename","fleet","party"]]))
            cli("batch",batch)
            p,_=load_project(path)
            self.assertEqual(p.animations[0].frames,[["hero",6],["hero",8]])
            self.assertEqual(p.animations[1].frames,[["party",5]])
            self.assertEqual(p.masks[0].asset,"hero")
            original=path.read_bytes()
            cli("remove","hero","--detach",ok=False)
            cli("meta-remove","party",ok=False)
            cli("map-set","level","0","0","hero",ok=False)
            self.assertEqual(path.read_bytes(),original)
            cli("render","level",str(root/"map.png"),"--map","--collision")
            cli("render","run",str(root/"anim.png"),"--anim","--frame","1")
            cli("render","hit",str(root/"mask.png"),"--mask")
            cli("export",root/"out")
            self.assertEqual((root/"out"/"map_collision_level.bin").read_bytes()[65],7)


if __name__=="__main__":
    unittest.main()
