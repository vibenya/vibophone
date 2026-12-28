#!/usr/bin/env python3
"""Native Settings.bundle. Scalar keys are seeded from the installed configuration."""
import plistlib
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'App/Settings.bundle'
root.mkdir(exist_ok=True)
def page(name, specs):
    with (root / (name+'.plist')).open('wb') as f:
        plistlib.dump({'PreferenceSpecifiers':specs, 'StringsTable':'Root'},f,sort_keys=False)
def group(title, footer=None):
    return {'Type':'PSGroupSpecifier','Title':title,**({'FooterText':footer} if footer else {})}
def child(title,file): return {'Type':'PSChildPaneSpecifier','Title':title,'File':file}
def number(title,key,default,lo,hi):
    return [group(title),{'Type':'PSSliderSpecifier','Key':key,'DefaultValue':default,'MinimumValue':lo,'MaximumValue':hi}]
def choice(title,key,default,values,titles=None):
    return {'Type':'PSMultiValueSpecifier','Title':title,'Key':key,'DefaultValue':default,'Values':values,'Titles':titles or list(map(str,values))}
page('Root',[group('Advanced settings','Changes apply when you return to Vibophone. Your saved sound and touch settings are preserved.'),
    child('Touch & note memory','Touch'),child('Melody sound','Lead'),child('Harmony pad','Pad'),child('Harmony arpeggio','Arp'),child('Harmony movement','Motion')])
rules='v4.advanced.rules.'
specs=[group('Note memory','Visible rings replay the same performed note. Repeating a note refreshes its fade. Slides leave one final note.'),
    choice('Remembered notes',rules+'memoryNoteCount',10,list(range(11))),
    choice('Fade duration',rules+'memoryFadeDuration',10,[5,10,15,30,60],['5 seconds','10 seconds','15 seconds','30 seconds','1 minute']),
    group('Time-only mode','With zero remembered notes, only the short time window below is used.')]
specs+=number('Time-only memory (seconds)',rules+'memoryDuration',1.2,0.15,5)
for title,field,value,lo,hi in [('Touch radius (pt)','repeatRadius',28,12,60),('Slide threshold (pt)','dragThreshold',32,16,80),('Scale step distance (pt)','degreeDistance',64,32,140),('Semitone distance (pt)','semitoneDistance',54,28,140),('Sideways sensitivity','verticalBias',0.65,0.25,2)]:
    specs+=number(title,rules+field,value,lo,hi)
page('Touch',specs)
# Defaults below only cover first installation; migration seeds saved per-patch values first.
fields=[('Waveform','waveform',.48),('Detune','detune',.12),('Sub oscillator','sub',0),('Cutoff','cutoff',.70),('Resonance','resonance',.24),('Drive','drive',.22),('Attack','attack',.03),('Decay','decay',.34),('Sustain','sustain',.78),('Release','release',.20),('Filter envelope','filterEnvelope',.30),('Modulation rate','modulationRate',.30),('Modulation depth','modulation',0),('Echo','echo',.18)]
for name,prefix in [('Lead','lead'),('Pad','pad'),('Arp','arp')]:
    defaults = dict(zip([f[1] for f in fields], ([.50,.18,0,.48,.10,.08,.33,.45,.74,.55,.12,.18,.06,0] if name == 'Pad' else [.80,.10,0,.44,.30,.17,.004,.14,.10,.09,.52,.42,.04,0] if name == 'Arp' else [f[2] for f in fields])))
    specs=[group('Sound','All sound controls range from 0 to 1.')]
    for title,field,value in fields: specs+=number(title,'v4.advanced.'+prefix+'.'+field,defaults[field],0,1)
    page(name,specs)
specs=number('Harmony volume','v4.advanced.harmonyGain',.65,0,1)
for title,field,value in [('Arpeggio rate','rate',.55),('Gate','gate',.48),('Swing','swing',0),('Pad rate','padRate',.35),('Pad depth','depth',.45),('Stereo width','width',.70)]:
    specs+=number(title,'v4.advanced.motion.'+field,value,0,1)
specs += [group('Pattern'),choice('Octaves','v4.advanced.motion.octaves',1,[1,2,3]),
    choice('Arpeggio pattern','v4.advanced.motion.pattern',0,[0,1,2,3],['Up','Down','Up & down','Outside in']),
    choice('Pad movement','v4.advanced.motion.padMotion',0,[0,1,2],['Sustained','Breathe','Pulse'])]
page('Motion',specs)
