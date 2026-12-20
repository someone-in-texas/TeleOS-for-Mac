'use strict'

// Between the painted sky and the road, each world has its own set of reliefs.
// Only the current world's plates live in memory. The view scrolls by saved
// track distance, so a checkpoint restores the same scenery without an RNG.
function flightLandmarks(ctx, { point, path, shape, glow, ellipse }, reduced) {
  const plates = new Map()
  const clamp = x => Math.max(0, Math.min(1, x))
  let landscape

  // Paint at a fixed scale once, including the haze at each formation's foot.
  // The origin is beside the track, with positive x pointing away from it.
  function illustration(type) {
    if (plates.has(type)) return plates.get(type)
    const layer = document.createElement('canvas')
    layer.width = 640
    layer.height = 896
    const c = layer.getContext('2d')
    if (!c) {
      plates.set(type, null)
      return null
    }
    c.scale(1.25, 1.25)
    c.translate(24, 448)
    function trace(color, outline) {
      c.fillStyle = color
      c.fill(new Path2D(outline))
    }
    function wash(top, bottom, ...colors) {
      const g = c.createLinearGradient(0, top, 0, bottom)
      colors.forEach((v, i) => g.addColorStop(i / (colors.length - 1), v))
      return g
    }
    function pool(x, y, rad, hue) {
      const g = c.createRadialGradient(x, y, 0, x, y, rad)
      g.addColorStop(0, hue)
      g.addColorStop(1, hue.slice(0, 7) + '00')
      c.fillStyle = g
      c.fillRect(x - rad, y - rad, rad * 2, rad * 2)
    }
    // Hyacinth shadows, fluted inner faces and slabs of orange caprock.
    function fin(x, y, sx, sy) {
      c.save()
      c.translate(x, y)
      c.scale(sx, sy)
      const face = 'M0 475L23 241 18 228 40 156 43 97 68 72 84 29 124 19 128 12 189 0 222 6 249 71 279 97 310 238 354 277 409 495Z'
      trace(wash(0, 500, '#923459', '#542056', '#321447', '#220e37'), face)
      trace(wash(18, 286, '#ff945b', '#ae3753', '#551742'), 'M17 367L23 241 18 228 40 156 43 97 68 72 84 29 124 19 113 52 95 61 78 140 63 152Z')
      trace(wash(10, 350, '#d95459', '#8a2852', '#3d1650'), 'M108 278L127 166 111 137 152 29 128 12 189 0 175 62 178 103 159 149 160 240 139 232Z')
      trace('#511946', 'M94 240L96 144 111 74 102 72 128 12 124 64 130 71Z')
      trace(wash(6, 325, '#77265c', '#421443', '#271137'), 'M189 0L222 6 249 71 279 97 310 238 354 277 363 410 215 360 201 193 216 148 198 119Z')
      trace('#ab3d55', 'M201 78L249 71 279 97 240 90 223 106Z')
      trace('#632556', 'M237 98L273 114 248 174 207 212Z')
      trace('#ffbc75', 'M68 72L84 29 124 19 128 12 189 0 222 6 185 6 168 13 130 18 123 24 89 34Z')
      trace('#ff7b52', 'M41 157L43 97 68 72 58 100 84 99 57 107Z')
      // Fluvial cuts descend at the same angle on the shaded and sunny faces.
      c.clip(new Path2D(face))
      for (const h of [44, 51, 92, 146, 159, 224, 262, 342]) {
        c.save()
        c.translate(0, h)
        c.scale(1, 0.55 + 0.45 * Math.sin(h) ** 2)
        trace('#240f3355', 'M0 15L61 3 75 7 132 -4 169 -3 215 -10 272 -6 258 -2 207 -2 169 2 123 2 82 12 69 9 0 35Z')
        trace('#ff925f72', 'M13 18L63 4 86 8 137 -1 105 6 81 13 64 10Z')
        trace('#ff947949', 'M130 -4L169 -3 215 -10 201 -4 161 0Z')
        c.restore()
      }
      trace('#ff8a6d72', 'M79 111L67 188 73 179 55 234 61 193ZM147 49L139 97 120 147Z')
      trace('#250c33a9', 'M176 111L178 172 214 152 167 193 154 281 157 188 151 168Z')
      c.restore()
    }
    function sandstone() {
      if (type === 3) {
        // Leave a low, sloping window under the wind-cut sandstone bridge.
        c.save()
        c.transform(1, 0.214, 0, 1, 0, -17)
        trace(wash(-358, 97, '#be475d', '#5c255b', '#32144d'),
          'M0 159L7 -80 18 -96 35 -216 81 -295 120 -305 151 -332 243 -356 326 -334 371 -282 405 -271 450 -44 455 160 325 124 327 -78 311 -180 283 -216 232 -240 183 -241 138 -210 116 -172 113 -116 152 -22 175 101Z')
        trace('#401648', 'M104 -121L107 -212 144 -253 178 -269 236 -255 283 -237 324 -185 351 -92 343 -33 320 -116 311 -180 283 -216 232 -240 183 -241 138 -210 116 -172Z')
        trace('#ed6657', 'M18 -96L35 -216 81 -295 120 -305 151 -332 243 -356 208 -330 155 -313 119 -279 84 -275 53 -177Z')
        trace('#ffb55f', 'M81 -295L120 -305 151 -332 243 -356 326 -334 245 -348 219 -339 153 -327 119 -298Z')
        trace('#fa7654', 'M239 -239L280 -227 323 -185 356 -108 348 -24 332 -82 316 -166 286 -213Z')
        trace('#73305d', 'M62 -211L97 -280 144 -295 106 -267 90 -221ZM242 -350L269 -332 292 -277 279 -294 251 -286ZM301 -324L369 -283 398 -186 358 -246 318 -271Z')
        trace('#fd916326', 'M22 -147L56 -222 71 -229 49 -146 80 -172 65 -90 -2 54Z')
        fin(4, -88, 0.45, 0.7)
        fin(286, -162, 0.47, 0.88)
        c.restore()
        return
      }
      fin(118, type === 1 ? -156 : -239, 0.86, 1.1)
      if (type === 0) {
        fin(69, -396, 0.59, 1.39)
        fin(7, -285, 0.37, 1.07)
        fin(115, -98, 0.82, 0.88)
      } else if (type === 1) {
        fin(26, -213, 1.03, 1)
        fin(-9, -54, 0.94, 0.7)
      } else {
        fin(122, -331, 0.66, 1.3)
        fin(62, -307, 0.32, 1.2)
        fin(0, -147, 0.64, 0.86)
      }
    }
    // Ribbons of bright lava break the far shelf into hanging basalt columns.
    function basalt() {
      const height = [305, 174, 336][type]
      pool(185, -height * 0.64, 202, '#fa362fa3')
      trace(wash(-height, 145, '#431033', '#271133', '#150928'),
        'M54 -104L120 -123 152 -267 238 -244 279 -72 330 -129 434 -137 388 277 115 312Z')
      function ledge(x, y, size, slope) {
        c.save()
        c.translate(x, y)
        c.scale(size, size)
        c.transform(1, slope, 0, 1, 0, 0)
        trace(wash(-6, 243, '#2f1439', '#1a102f', '#140e29'), 'M0 0L52 -18 283 -20 249 56 218 114 190 216 146 248 94 191 77 120 47 112Z')
        trace('#a1253e', 'M0 0L54 14 112 173 102 175 77 120 47 112Z')
        trace('#4d1835', 'M24 30L47 33 80 105 59 93ZM82 22L106 18 137 149Z')
        trace('#e83931', 'M0 0L52 -18 283 -20 236 -13 137 -9 83 4 65 23 52 13Z')
        trace('#ff994c', 'M0 0L115 -8 64 7 60 13 76 25 98 100 72 38 51 14Z')
        trace(wash(13, 356, '#ffac52', '#ff2f19', '#fe2d2800'), 'M49 12L62 15 58 159 53 114 52 371ZM71 33L76 52 71 291Z')
        trace('#5f2138', 'M151 4L197 -2 164 98 166 135 153 165 160 87Z')
        trace('#ff4439', 'M183 0L212 -9 169 17 177 45 162 91 169 46 160 16Z')
        trace('#511839', 'M79 16L100 8 127 89 108 73 106 131ZM217 -9L270 -9 222 37 205 99 212 44Z')
        trace('#f44a35', 'M28 -1L145 -17 115 -7 82 -9 66 -3ZM171 -3L143 27 152 43 141 39 136 28Z')
        trace('#1e0c29', 'M24 27L51 70 46 46 53 97ZM141 101L157 74 151 117 168 160 147 144Z')
        pool(52, 18, 74, '#ff48196f')
        c.restore()
      }
      if (type !== 1) ledge(137, -height, 1.02, -0.056)
      if (type === 0) ledge(42, -169, 1.46, 0.08)
      if (type === 1) ledge(0, -167, 1.58, 0.17)
      if (type === 2) {
        ledge(68, -241, 0.74, -0.19)
        ledge(1, -43, 1.74, -0.12)
      }
      // A second eruption below the ledges picks out a broken foreground rim.
      pool(185, 52, 165, '#fb2837cf')
      trace(wash(8, 108, '#381130', '#180e2a'), 'M0 17L22 -42 89 -32 133 22 199 39 240 16 291 20 310 45 379 72 415 153 394 231 64 276Z')
      trace('#b41936', 'M0 17L22 -42 89 -32 133 22 112 25 79 -26 21 -34Z M196 42L240 16 291 20 255 32 249 82Z')
      trace('#ff994b', 'M133 22L199 39 235 18 202 44 183 42ZM61 -36L92 -31 84 -29Z')
    }
    function glacier(night) {
      const crest = night ? '#84d6ff' : '#cbffff'
      const poolBlue = night ? '#498bff' : '#7ffcff'
      function spire(x, y, size, lean) {
        c.save()
        c.translate(x, y)
        c.transform(size, 0, lean, size, 0, 0)
        trace(wash(0, 375, night ? '#2c67ce' : '#7ef7fc', night ? '#113775' : '#2955b3', '#152460'),
          'M0 0L105 149 123 263 154 307 145 422 -41 432 -50 267 -26 129Z')
        trace(wash(0, 255, night ? '#294e9a' : '#5fbfff', night ? '#0a1b46' : '#164899'),
          'M0 0L105 149 123 263 154 307 145 422 27 372 47 132Z')
        trace(wash(0, 255, crest, poolBlue, '#2748cc26'), 'M0 0L7 58 -1 106 8 129 -5 204 -37 201 -26 129Z')
        trace('#ecffffb0', 'M0 0L-6 91 -16 111 -7 104 -25 199 -9 152 -7 126 17 112 7 108Z')
        trace(night ? '#142052' : '#3665bc', 'M2 5L52 88 74 166 63 211 43 130Z')
        trace(poolBlue + '83', 'M0 1L36 59 23 51 41 127ZM47 133L101 148 67 149 59 188ZM33 208L47 132 53 170 71 159 50 184Z')
        trace(crest, 'M-26 129L0 0 29 43 1 10Z')
        trace('#cafcff80', 'M12 119L27 180 14 168 0 216 8 160ZM-13 224L43 194 83 204 43 200Z')
        c.restore()
      }
      function shelf(x, y, scale) {
        c.save()
        c.translate(x, y)
        c.scale(scale, scale)
        trace(wash(-120, 139, night ? '#3151a5' : '#62d6ff', night ? '#142c61' : '#214394', night ? '#0b1645' : '#132862'),
          'M0 0L142 -52 266 -68 327 -101 430 -114 439 374 38 375 8 234 28 150 16 88 36 73Z')
        trace(wash(-135, 23, night ? '#373e9a' : '#87d6fd', night ? '#4f96d6' : '#b5f6fa'),
          'M0 0L142 -52 266 -68 327 -101 430 -114 379 -78 320 -87 251 -37 186 -36 127 -9 76 -13 56 4Z')
        trace(night ? '#27488d' : '#308ccc', 'M53 5L76 -10 96 -6 82 13 64 130 65 33Z')
        trace('#82e7ff99', 'M194 -37L216 -36 187 8 190 43 168 126 182 39 177 1ZM95 -6L127 -8 104 82 113 4 96 3Z')
        trace('#a7ebff80', 'M28 4L41 3 49 53ZM123 -8L132 15 124 27 142 55 119 31 91 31 122 25 126 15Z')
        trace(crest, 'M0 0L71 -26 19 -3 55 0 76 -16 127 -12 186 -39 251 -41 320 -87 251 -33 187 -32 127 -5 76 -9 56 5Z')
        trace('#1957a5', 'M61 -7L126 -32 107 -24 135 -40 117 -26 165 -39 106 -19Z')
        trace('#365baf9a', 'M52 51L32 124 54 112 91 131 124 83 140 64 146 145 84 147 36 224 62 120Z')
        trace('#aceffa69', 'M160 -27L169 -13 162 32 165 -12 156 -19ZM38 -9L122 -44 145 -42 121 -48 70 -30Z')
        trace(wash(-3, 112, '#57d7ff6e', '#25488300'), 'M13 2L36 4 68 136 21 72Z M161 -27L180 -29 146 138Z')
        pool(100, -17, 92, night ? '#48eaff33' : '#48eaff57')
        c.restore()
      }
      // The broad blue foot ties the formations to the water. A notch
      // between the opposing shelves reveals the far, painted glacier.
      trace(wash(-130, 160, night ? '#133974' : '#2d70b6', night ? '#0c214c' : '#17458c', '#071233'),
        'M-7 122L14 11 128 -14 195 -124 463 -96 477 260 86 294 30 212Z')
      if (type === 3) {
        spire(325, -324, 1.55, 0.04)
        spire(212, -208, 1.19, -0.03)
        shelf(65, -103, 1.07)
        if (!night) shelf(-8, -6, 1.34)
      } else if (type === 0) {
        spire(182, -399, 1.35, 0.33)
        spire(329, -262, 1.22, -0.33)
        spire(68, -175, 1.31, 0.07)
        shelf(6, -18, 1.1)
      } else if (type === 1) {
        spire(327, -278, 1.22, -0.33)
        spire(167, -224, 0.89, 0.18)
        shelf(0, -133, 1.18)
        if (night) spire(61, -105, 0.8, 0.04)
        else shelf(23, 8, 1.03)
      } else {
        spire(319, -288, 1.38, -0.32)
        spire(134, -337, 1.29, -0.11)
        spire(62, -91, 0.87, 0.09)
        if (!night) shelf(7, -23, 1.08)
      }
      trace(wash(-12, 180, '#144a9a', '#081242'),
        'M-4 92L40 34 77 44 184 1 209 19 284 -49 366 -72 463 -54 472 279 19 266Z')
      trace(wash(-32, 149, night ? '#4baee4' : '#9cfafd', '#145dc734'),
        'M14 86L40 34 77 44 184 1 127 46 82 85 66 69 42 105ZM209 19L284 -49 366 -72 292 -29 249 55Z')
      trace(crest + 'b6', 'M24 56L40 34 77 44 184 1 133 27 80 49 40 40Z')
      if (night && type !== 3) spire(type === 0 ? 227 : 167, type === 2 ? -77 : -135, 0.85, 0.16)
      // Hairline reflections break up where the shelves meet the basin.
      trace(wash(74, 184, night ? '#78c7ff66' : '#55e4ff60', '#63d9ff00'),
        'M-18 116L48 105 191 109 88 114ZM94 120L183 124 426 100 284 119 202 125ZM19 154L82 149 329 142 263 151 48 156ZM211 140L227 133 437 121 399 133Z')
      trace('#7acefc6e', 'M0 132L28 128 58 132 98 131 72 136Z M110 131L212 127 180 132Z M248 155L289 151 310 153Z')
      pool(127, 96, 132, '#48cfff38')
    }
    function district() {
      const cyan = type === 1
      const neon = cyan ? '#66fdff' : '#ff88ef'
      function tower(x, y, width, crown, dark) {
        c.save()
        c.translate(x, y)
        c.scale(width / 150, 1)
        const face = wash(-41, 60 - y, dark ? '#252155' : '#674195', '#1a1649', '#511a64')
        c.fillStyle = face
        c.fillRect(0, 0, 152, 254 - y)
        trace('#110f35', 'M0 0L48 21V684H0Z')
        trace('#ba6fb9', 'M0 0L115 -4 152 10 48 21Z')
        if (crown) {
          trace(face, 'M16 3V-39L85 -46 121 -38V10L58 14Z')
          trace('#170e3f', 'M16 3V-39L58 -30V14Z')
          trace(neon, 'M14 -39L86 -46 118 -40 72 -40Z')
          trace('#d769bc', 'M52 -40L55 -98 58 -40ZM72 -39L73 -72 75 -39Z')
        }
        trace(cyan ? '#3bdbff' : '#fa62c8', 'M0 0L47 19 151 9 51 25 49 238 44 24 3 6 3 91Z')
        c.fillStyle = dark ? '#af82df' : '#ffc6ec'
        for (let j = 0; j < 11; j++) {
          for (let i = 0; i < 5; i++) {
            if ((j * 3 + i * 2) % 8 > 4) continue
            c.fillRect(59 + i * 17, 34 + j * 14 - i, 10, 4)
          }
        }
        trace(neon, 'M6 18L9 20 10 171 6 183ZM17 26L20 27V136L17 145ZM28 35L31 37V104L28 110Z')
        trace('#17103a', 'M125 189L152 184 152 610 87 635Z')
        trace('#fa82ff87', 'M0 223L46 196 150 195 47 203 46 306 39 211Z')
        pool(45, 23, 68, neon + '67')
        c.restore()
      }
      tower(171, -304, 143, true, true)
      tower(309, -274, 135, type === 1, false)
      tower(74, type === 0 ? -334 : -177, 142, type !== 2, false)
      tower(1, type === 2 ? -288 : -109, 134, false, true)
      tower(185, -75, 200, false, true)
    }
    function garden() {
      // Long split leaves curve toward the light, with the vein following
      // the blade. A hanging pod is always rooted above the road shoulder.
      function leaf(x, y, angle, size, lit) {
        c.save()
        c.translate(x, y)
        c.rotate(angle)
        c.scale(size, size)
        const blade = 'M0 0Q-78 -44 -88 -145L-64 -130 -90 -167Q-86 -209 -69 -227L-50 -200 -63 -242Q-49 -269 0 -313C0 -251 64 -232 64 -194L44 -171 68 -185Q83 -152 66 -105L35 -97 63 -93Q46 -32 0 0Z'
        trace(wash(-317, 0, lit ? '#9aff99f0' : '#5ef9f5e6', lit ? '#008883d1' : '#036f8fe8', '#062d45'), blade)
        trace(wash(-318, -22, '#015e7e50', '#08134393', '#0a2744c8'), 'M0 0Q-42 -180 0 -313C0 -251 64 -232 64 -194L44 -171 68 -185Q83 -152 66 -105L35 -97 63 -93Q46 -32 0 0Z')
        trace('#92ffdab0', 'M0 0Q-42 -180 0 -313Q-33 -137 0 0')
        trace('#8cffca72', 'M-19 -202Q-43 -238 -37 -267Q-46 -235 -19 -213Q-9 -239 20 -251Q-3 -236 -19 -202ZM-21 -149Q-62 -187 -69 -220Q-62 -191 -21 -159Q-5 -185 41 -213Q-7 -172 -21 -149Z')
        trace('#46dae59e', 'M-14 -106Q-58 -135 -78 -169Q-43 -131 -14 -116Q5 -130 57 -155Q17 -133 -14 -106ZM-7 -59Q-38 -70 -75 -123Q-41 -88 -7 -64L41 -80Z')
        trace('#adffe298', 'M-86 -177Q-80 -209 -69 -227L-66 -220 -77 -160ZM-63 -242Q-49 -269 0 -313L-53 -227Z')
        trace('#82fff226', 'M10 -220Q53 -197 38 -145Q31 -184 10 -220ZM53 -72L20 -50 36 -75Z')
        c.restore()
      }
      function pod(x, y, size) {
        c.save()
        c.translate(x, y)
        c.scale(size, size)
        trace('#082740', 'M307 -132C63 -202 -23 -97 0 0Q1 -116 143 -107Q248 -98 284 -21Z')
        trace('#407e59', 'M307 -132C63 -202 -23 -97 0 0Q-3 -153 170 -139Q252 -131 273 -102Z')
        trace('#69cca5', 'M6 -84Q61 -180 290 -133Q88 -155 6 -84Z')
        pool(0, 44, 102, '#ff7ec980')
        trace(wash(-9, 119, '#35215b', '#d851c1', '#ffdaaf'), 'M-5 -11C-11 28 -49 39 -45 64Q-43 79 0 121Q43 79 46 64C50 38 10 24 5 -11Z')
        trace(wash(4, 105, '#504992', '#fd89bd', '#fff2bb'), 'M0 4Q-41 72 0 115Q37 76 0 4')
        trace('#fffabb', 'M1 39Q-13 66 0 91Q11 76 1 39')
        trace('#b6ffca', 'M-6 -10Q-4 8 -32 36L-5 21 1 38 9 20 29 36Q8 6 5 -11Z')
        c.restore()
      }
      // Tangled roots, then broad fans at different angles and depths.
      trace(wash(-203, 119, '#06445a', '#10304a', '#041932'), 'M7 99Q36 -65 160 -38L234 -243Q352 -144 482 -183L520 271 37 241Z')
      trace('#057369', 'M12 114Q36 -65 160 -38Q48 -29 12 114ZM92 130Q146 -182 348 -222Q150 -151 92 130Z')
      trace('#091e34', 'M327 240Q196 54 263 -245Q307 -328 481 -257C269 -189 454 -77 457 67L471 262Z')
      leaf(296, -21, 0.29, 1.03, false)
      leaf(327, 35, -0.24, type === 2 ? 0.77 : 1.34, true)
      if (type === 0) {
        leaf(214, -181, -0.89, 0.67, true)
        leaf(204, 28, 0.42, 0.94, false)
      } else if (type === 1) {
        leaf(279, 21, -0.54, 1.56, false)
        leaf(421, 80, -0.11, 1.22, true)
        leaf(183, 56, -0.45, 0.91, true)
      } else {
        leaf(357, 24, -0.07, 1.41, false)
        leaf(281, 16, -0.89, 1, true)
      }
      leaf(392, 104, -0.89, 1.25, false)
      if (type === 0) {
        pod(179, -249, 0.72)
        pod(99, -190, 1.16)
      } else if (type === 2) {
        pod(95, -181, 0.96)
      }
      leaf(215, 126, -0.86, type === 1 ? 0.8 : 0.68, true)
      leaf(230, 191, -0.44, type === 1 ? 1.08 : 0.71, false)
      leaf(309, 167, 0.53, 1.07, true)
      leaf(219, 186, -1.2, 0.72, false)
      trace('#23ab92a6', 'M22 164C65 80 224 118 380 -12Q348 78 180 109Q85 115 22 164Z')
      trace('#082244', 'M108 179C132 85 242 172 432 24Q316 154 180 162Q125 158 108 179Z')
      pool(238, -81, 184, '#1ec89d43')
    }
    function obsidian() {
      function fragment(x, y, size, lean) {
        c.save()
        c.translate(x, y)
        c.transform(size, 0, lean, size, 0, 0)
        trace(wash(-16, 191, '#672136', '#310f27', '#1e1025'),
          'M0 0L17 -7 43 -6 63 -16 104 -8 114 0 149 -2 138 31 123 41 107 95 94 103 86 192 57 154 52 113 27 91 24 53Z')
        trace('#1b0c21', 'M51 21L149 -2 138 31 123 41 107 95 94 103 86 192 75 123 67 134 56 94Z')
        trace('#87203a', 'M0 0L13 23 31 41 42 73 57 89 71 155 50 113 27 91 24 53Z')
        trace('#712333', 'M0 0L17 -7 43 -6 63 -16 104 -8 114 0 149 -2 80 16 69 13 51 21Z')
        trace('#ff9843', 'M0 0L17 -7 43 -6 63 -16 104 -8 45 -5 24 -1 39 10Z')
        trace('#f76235', 'M52 21L68 12 82 16 149 -2 99 14 81 19 67 16 61 31 52 64Z')
        trace('#59172e', 'M92 15L85 61 88 76 75 100 101 68 97 55 108 28 131 21 123 41 114 43 116 62 91 104 82 143 81 126 70 110 71 27Z')
        trace('#aa4635', 'M33 15L49 21 26 24ZM131 7L118 21 106 24Z')
        trace('#ffb15e', 'M9 0L19 -4 25 -1 19 -2 37 10Z')
        c.restore()
      }
      if (type === 0) {
        fragment(270, -371, 1.59, -0.17)
        fragment(38, -175, 1.81, -0.17)
        fragment(144, -295, 0.46, 0.2)
      } else if (type === 1) {
        fragment(138, -261, 2.21, 0.18)
        fragment(80, -163, 0.68, -0.22)
        fragment(201, 21, 1.25, -0.42)
      } else {
        fragment(206, -281, 0.93, -0.26)
        fragment(85, -76, 2.16, -0.2)
        fragment(73, -248, 0.34, 0.18)
      }
      fragment(11, -49, 0.31, 0.22)
      fragment(127, 59, 0.49, -0.19)
    }
    switch (landscape) {
      case 'canyon':
        sandstone()
        break
      case 'polar':
        glacier(false)
        break
      case 'midnight':
        glacier(true)
        break
      case 'ember':
        basalt()
        break
      case 'neon':
        district()
        break
      case 'bloom':
        garden()
        break
      case 'eclipse':
        obsidian()
        break
    }
    // Fade every plate to zero before its boundaries, even where vines and
    // ice teeth extend past the edges. No seams through a turn or on Retina.
    c.globalCompositeOperation = 'destination-in'
    const mist = c.createLinearGradient(0, -448, 0, 264)
    mist.addColorStop(0, '#ffffff00')
    mist.addColorStop(0.056, '#fff')
    mist.addColorStop(0.68, '#fff')
    mist.addColorStop(0.84, '#ffffffa6')
    mist.addColorStop(1, '#ffffff00')
    c.fillStyle = mist
    c.fillRect(-24, -448, 512, 717)
    const haze = c.createLinearGradient(-24, 0, 486, 0)
    haze.addColorStop(0, '#ffffff00')
    haze.addColorStop(0.05, '#fff')
    haze.addColorStop(0.64, '#fff')
    haze.addColorStop(1, '#ffffff00')
    c.fillStyle = haze
    c.fillRect(-24, -448, 512, 717)
    plates.set(type, layer)
    return layer
  }

  // A train runs on its own sloping viaduct outside the racing line. The
  // pylons belong to the track, the train has a smaller relative speed.
  function transit(side, u, flow) {
    const rail = (z, rise) => {
      const p = point(side * 1.53, z)
      const size = p.k * u
      return { x: p.x, y: p.y - (157 + rise) * size, size }
    }
    const vanishing = rail(0.08, 0)
    const near = rail(0.35, 0)
    function fog(color) {
      const g = ctx.createLinearGradient(vanishing.x, vanishing.y, near.x, near.y)
      g.addColorStop(0, color + '00')
      g.addColorStop(1, color)
      return g
    }
    const top = []
    const bottom = []
    for (let i = 0; i <= 22; i++) {
      const z = 0.064 + i * 0.045
      top.push(rail(z, 0))
      bottom.push(rail(z, -21))
    }
    for (let i = 0; i < 6; i++) {
      const z = flow % 0.225 + 0.225 * i
      if (z < 0.12 || z > 1.06) continue
      const p = rail(z, 0)
      ctx.globalAlpha = Math.min(0.8, (z - 0.12) * 3)
      const d = p.size * 15
      shape('#191037', [p.x - d, p.y, p.x + d, p.y, p.x + d * 1.3, p.y + d * 22, p.x - d * 0.6, p.y + d * 22])
      path([p, { x: p.x, y: p.y + d * 16 }], '#6e3988', d * 0.4)
    }
    ctx.globalAlpha = 0.9
    shape(fog('#1d0d40'), [...top, ...bottom.reverse()].flatMap(p => [p.x, p.y]))
    path(top, fog('#ff8aff'), 2 * u)
    path(bottom, fog('#9e48c1'), u)
    for (let i = 0; i < 10; i++) {
      const z = ((flow * 0.42 + 0.18 + i * 0.108) % 1.08) - 0.07
      if (i % 5 === 4 || z < 0.09 || z > 0.99) continue
      const nose = i % 5 === 3
      const a = rail(z, 4)
      const b = rail(z + 0.105, 4)
      const roof = rail(z + (nose ? 0.078 : 0.105), 39)
      const tail = rail(z, 39)
      ctx.globalAlpha = clamp((z - 0.09) * 4)
      shape('#29234d', [a.x, a.y, b.x, b.y, roof.x, roof.y, tail.x, tail.y])
      path([tail, roof, b], '#bafffc', 4 * a.size)
      path([rail(z, 9), rail(z + 0.103, 9)], '#ef85ff', 3 * a.size)
      for (let j = 0; j < (nose ? 3 : 5); j++) {
        const v = z + j * 0.02 + 0.003
        path([rail(v, 24), rail(v + 0.016, 24)], '#55fff5', 11 * a.size)
      }
      if (nose) glow(b.x, b.y, 52 * b.size, '#62f1ffe8')
    }
    ctx.globalAlpha = 1
  }

  // Match the center-cropped eclipse plate. Broken spans leave openings to
  // the corona. Each joint travels on the same shallow ellipse as its span.
  function orbit(w, h, flow, camera) {
    const height = Math.max(h, w * 941 / 1672)
    const radius = height * 0.504
    const drift = 0.39 * Math.sin(0.28 * flow)
    ctx.save()
    ctx.translate(w / 2 + w * camera.curve * 0.092, h / 2 - height * 0.386)
    ctx.rotate(-0.21)
    ctx.scale(radius, radius)
    const corner = (t, r, offset) => ({ x: Math.cos(t) * r, y: Math.sin(t) * 0.207 * r + offset })
    function facet(hue, a, b, c, d) {
      shape(hue, [a.x, a.y, b.x, b.y, c.x, c.y, d.x, d.y])
    }
    // The back fragments sit higher on the projection. The exposed copper
    // section alternates between sunlight and silhouette as spans turn.
    for (const i of [17, 16, 11, 10, 8, 7, 6, 4, 3, 2, 0]) {
      const t = i * Math.PI / 9 + drift
      const end = t + (i % 4 ? 0.332 : 0.248)
      const high = i % 3 === 0 ? 0.044 : 0.03
      const inner = corner(t, 0.87, 0)
      const outer = corner(t, 1.03, 0)
      const next = corner(end, 1.03, 0)
      const far = corner(end, 0.87, 0)
      const base = corner(t, 1.03, high)
      const foot = corner(end, 1.03, high)
      const innerBase = corner(t, 0.87, high)
      const copper = i < 9 ? '#ff903e' : '#b93523'
      facet('#281226', inner, far, corner(end, 0.87, high), innerBase)
      facet('#803132', inner, outer, base, innerBase)
      facet('#471329', far, next, foot, corner(end, 0.87, high))
      facet('#190d22', outer, next, foot, base)
      facet(i < 9 ? '#4b1927' : '#321125', inner, far, next, outer)
      path([inner, far], copper, 0.007)
      const mid = t + (end - t) * 0.5
      path([corner(mid, 0.88, 0), corner(mid, 1.02, 0)], '#230c23', 0.005)
      path([outer, next], '#bf412e', 0.004)
      if (i % 2) {
        facet('#221127', corner(t, 0.81, -0.04), corner(t, 1.15, -0.04), corner(t, 1.15, high), innerBase)
        path([corner(t, 0.81, -0.04), corner(t, 1.15, -0.04)], '#f07333', 0.009)
        path([corner(t, 0.9, -0.057), corner(t, 0.9, -0.109)], '#50212b', 0.012)
      } else {
        path([corner(t, 0.92, 0), corner(end, 0.92, 0)], '#c3532d', 0.004)
        path([corner(t, 1.03, 0.018), corner(t + 0.092, 1.03, 0.018)], '#ffbe67', 0.006)
      }
      if (i % 3 === 0) {
        path([corner(end, 1.03, 0), corner(end, 1.03, high)], '#ff7a34', 0.006)
        path([corner(end, 1.025, high), corner(end, 0.87, high)], '#a43225', 0.008)
      }
      if (i % 4 === 0) {
        const x = Math.cos(t)
        const y = Math.sin(t)
        shape('#291124', [x * 1.12, y * 0.23 + 0.04, x * 1.18, y * 0.23 + 0.065, x * 1.11, y * 0.23 + 0.089])
      }
    }
    ctx.restore()
  }

  function place(type, side, x, y, sx, sy, opacity) {
    const plate = illustration(type)
    if (!plate) return
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(side * sx, sy)
    ctx.globalAlpha = opacity
    ctx.drawImage(plate, -24, -448, 512, 716.8)
    ctx.restore()
  }

  return function (r, w, h, u, clock, flow, camera, light) {
    const world = Circuit.worlds[r.world].id
    if (world !== landscape) {
      for (const plate of plates.values()) if (plate) plate.width = 0
      plates.clear()
      landscape = world
    }
    const course = r.kind === 'tour' ? r.level : r.world
    const side = course % 2 ? 1 : -1
    const icy = world === 'polar' || world === 'midnight'
    const sway = Math.sin(flow * 0.4 + course) * 0.048
    if (world === 'eclipse') orbit(w, h, flow + course, camera)
    if (world === 'canyon') {
      const x = w * (0.5 + side * (0.141 + sway * 0.52) + camera.curve * 0.125)
      place(3, side, x, h * 0.458 + camera.lift * h * 0.22, 0.61 * u, 0.36 * u, 0.985)
    }
    if (icy) {
      for (const dir of [-1, 1]) {
        const x = w * (0.5 + dir * (0.198 + dir * sway) + camera.curve * 0.235)
        place(3, dir, x, h * (0.465 + camera.lift * 0.18 + dir * 0.015), 1.25 * u, (0.54 + dir * (sway + 0.085)) * u, 0.87)
      }
    }
    const stretch = icy ? 1.47 : world === 'bloom' ? 1.56 : 1.27
    const step = world === 'neon' ? 0.38 : 0.423
    // Keep the same formation as the leading slot wraps past the ridge.
    for (let j = 0; j < 4; j++) {
      for (const dir of [-1, 1]) {
        const depth = flow + (dir + 1) * 0.083 + course * 0.075
        const z = depth % step + j * step
        if (z < 0.055 || z > 1.19) continue
        const index = Math.floor(depth / step) + 120 - j + dir
        const type = (index + Math.floor(index / 5)) % 3
        const lane = dir * (1.24 + (index % 4) * 0.042)
        const p = point(lane, z)
        const scale = p.k * u
        const edge = 24 * scale * stretch
        if (p.x < -edge || p.x > w + edge) continue
        const elevation = (world === 'bloom' ? 1.19 : 0.91) + 0.21 * Math.sin(index * 1.745)
        // A rise can lift the road above the painted valley. Keep the foot
        // of each distant formation in the haze, then follow the shoulder.
        const foot = p.y + h * 3.15 * Math.max(0, 0.43 - p.y / h) ** 2
        const haze = clamp((z - 0.055) * 2.94)
        const opacity = haze * haze * (3 - 2 * haze)
        place(type, dir, p.x, foot, scale * stretch, scale * elevation, opacity)
        if (world === 'canyon' || icy) {
          const sun = light(lane, z)
          const height = world === 'canyon' ? [373, 205, 301][type] : [165, 130, 290][type]
          const x = p.x + dir * scale * 116
          const y = foot - height * scale * elevation
          ctx.globalAlpha = sun.energy * opacity * 0.59
          glow(x, y, 108 * scale, sun.sky + 'bc')
          ctx.globalAlpha = 1
        }
      }
    }
    if (world === 'neon') transit(side, u, flow)
    if (!reduced.matches && (world === 'ember' || world === 'bloom')) {
      const fire = world === 'ember'
      for (let i = 0; i < 32; i++) {
        const z = (i * 0.3771 + flow * 0.48) % 1
        const p = point((i % 2 ? 1 : -1) * (1.32 + (i * 0.784) % 0.75), z)
        const size = u * p.k
        const y = p.y - (35 + 166 * Math.sin(0.7 * i) ** 2 + 19 * Math.sin(i + clock)) * size
        ctx.globalAlpha = Math.min(1, z * 4) * (fire ? 0.72 : 0.37)
        if (fire) glow(p.x, y, 17 * size, '#ff7840ed')
        ellipse(p.x, y, 2.3 * size, 2.9 * size, fire ? '#ffb869' : '#60eed9')
      }
      ctx.globalAlpha = 1
    }
  }
}
