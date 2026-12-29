#!/usr/bin/env python3
"""Bakes a looping Tessendorf FFT ocean (run once on a PC; the phone only reads the result).
assets/sea/ocean_disp.bin : 64 frames 128x128 RGBA8 = height, x shift, z shift, breaking foam (from the Jacobian, with decay)
assets/sea/ocean_slope.bin: 64 frames 128x128 RG8   = surface slopes
Units: the height has a standard deviation of 1; the game scales it (SeaWaves.amplitude()). Waves travel along +x."""
import numpy as np
N, F, L, T, G = 128, 64, 96.0, 16.0, 9.81
SIGMA = 0.30            # m, sea state the steepness / foam is computed for
RH, RS = 4.0, 0.9       # stored ranges: height +-RH units, slope +-RS
rng = np.random.default_rng(1207)
k1 = 2*np.pi*np.fft.fftfreq(N, d=L/N)
KX, KZ = np.meshgrid(k1, k1)
K = np.hypot(KX, KZ); K[0, 0] = 1
V = 9.5                                  # wind m/s
Lw = V*V/G
cosw = KX/K
spec = np.exp(-1/(K*Lw)**2)/K**4 * np.where(cosw > 0, cosw**4, 0.04*cosw**4) * np.exp(-(K*0.20)**2)
spec[0, 0] = 0
h0 = (rng.standard_normal((N, N)) + 1j*rng.standard_normal((N, N)))*np.sqrt(spec/2)
h0c = np.conj(np.roll(h0[::-1, ::-1], (1, 1), (0, 1)))
w0 = 2*np.pi/T
W = np.floor(np.sqrt(G*K)/w0 + 0.5)*w0
W[0, 0] = 0
ifft = lambda a: np.real(np.fft.ifft2(a))*N*N
def spectrum(t):
    return h0*np.exp(-1j*W*t) + h0c*np.exp(1j*W*t)
norm = SIGMA/np.std(ifft(spectrum(0)))
H, DX, DZ, SX, SZ, J = [], [], [], [], [], []
for f in range(F):
    s = spectrum(f*T/F)*norm
    H.append(ifft(s))
    dx = 1j*KX/K*s; dz = 1j*KZ/K*s      # choppy: points move towards the crests
    DX.append(ifft(dx)); DZ.append(ifft(dz))
    SX.append(ifft(1j*KX*s)); SZ.append(ifft(1j*KZ*s))
    jxx = 1 + 1.15*ifft(1j*KX*dx); jzz = 1 + 1.15*ifft(1j*KZ*dz); jxz = 1.15*ifft(1j*KZ*dx)
    J.append(jxx*jzz - jxz*jxz)
H, DX, DZ, SX, SZ, J = map(np.array, (H, DX, DZ, SX, SZ, J))
if np.corrcoef(DX[0].ravel(), SX[0].ravel())[0, 1] < 0:   # the shift must point towards the crest
    DX, DZ = -DX, -DZ
thr = np.quantile(J, 0.14)
foam = np.zeros((N, N)); FO = np.zeros_like(H)
for lap in range(3):                      # foam is born where the surface folds, then fades: 3 laps = seamless loop
    for f in range(F):
        born = np.clip((thr - J[f])*4.0, 0, 1)
        soft = (foam + np.roll(foam, 1, 0) + np.roll(foam, -1, 0) + np.roll(foam, -1, 1))/4
        foam = np.maximum((foam*0.7 + soft*0.3)*0.93, born)
        FO[f] = foam
q = lambda a, r: np.clip(np.round((a/r*0.5 + 0.5)*255), 0, 255).astype(np.uint8)
u = SIGMA
disp = np.stack([q(H/u, RH), q(1.15*DX/u, RH), q(1.15*DZ/u, RH), np.round(FO*255).astype(np.uint8)], -1)
disp.tofile('assets/sea/ocean_disp.bin')
np.stack([q(SX, RS), q(SZ, RS)], -1).tofile('assets/sea/ocean_slope.bin')

print('J thr', thr, 'foam cover', (FO > 0.3).mean(), 'slope max', np.abs(SX).max(), 'h max', np.abs(H/u).max())
