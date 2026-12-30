# Third-party licenses

The app itself is under the [GNU Affero General Public License, version 3](LICENSE). This file covers the fonts and libraries that are copied into this repository, each of which keeps its own license.

Ruby gems, npm packages and the mobile and desktop apps' dependencies are not copied here. They are downloaded when the app is built, with their own license files.

## Fonts

**Geist** and **Geist Mono**, in `app/assets/fonts/` and `mobile/assets/fonts/`, are under the SIL Open Font License 1.1.

```text
Copyright (c) 2023 Vercel, in collaboration with basement.studio

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
http://scripts.sil.org/OFL

-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION AND CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
```

## Icons

**Lucide** icons in `mobile/assets/icons/lucide/` are under the ISC license, and some under the MIT license. Their notices are in [that folder's LICENSE](mobile/assets/icons/lucide/LICENSE).

## JavaScript libraries

These are in `vendor/javascript/`. Pickr's stylesheet is also in `app/assets/tailwind/simonweb_pickr.css`.

### MIT License

| Library | Version | Copyright |
| --- | --- | --- |
| @floating-ui/core | 1.7.0 | Copyright (c) 2021-present Floating UI contributors |
| @floating-ui/dom | 1.7.0 | Copyright (c) 2021-present Floating UI contributors |
| @floating-ui/utils | 0.2.12 | Copyright (c) 2021-present Floating UI contributors |
| @github/hotkey | 3.1.1 | Copyright (c) 2019-2020 GitHub, Inc. |
| @simonwep/pickr | 1.9.1 | Copyright (c) 2018 - 2021 Simon Reinisch |

```text
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### ISC License

| Library | Version | Copyright |
| --- | --- | --- |
| d3-array | 3.2.4 | Copyright 2010-2023 Mike Bostock |
| d3-axis | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3-brush | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3-chord | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-color | 3.1.0 | Copyright 2010-2022 Mike Bostock |
| d3-contour | 4.0.2 | Copyright 2012-2023 Mike Bostock |
| d3-delaunay | 6.0.4 | Copyright 2018-2021 Observable, Inc.; Copyright 2021 Mapbox |
| d3-dispatch | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-drag | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3-dsv | 3.0.1 | Copyright 2013-2021 Mike Bostock |
| d3-fetch | 3.0.1 | Copyright 2016-2021 Mike Bostock |
| d3-force | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3-format | 3.1.0 | Copyright 2010-2021 Mike Bostock |
| d3-geo | 3.1.1 | Copyright 2010-2024 Mike Bostock |
| d3-hierarchy | 3.1.2 | Copyright 2010-2021 Mike Bostock |
| d3-interpolate | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-polygon | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-quadtree | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-random | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-scale-chromatic | 3.1.0 | Copyright 2010-2024 Mike Bostock |
| d3-scale | 4.0.2 | Copyright 2010-2021 Mike Bostock |
| d3-selection | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3-time-format | 4.1.0 | Copyright 2010-2021 Mike Bostock |
| d3-time | 3.1.0 | Copyright 2010-2022 Mike Bostock |
| d3-timer | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-transition | 3.0.1 | Copyright 2010-2021 Mike Bostock |
| d3-zoom | 3.0.0 | Copyright 2010-2021 Mike Bostock |
| d3 | 7.9.0 | Copyright 2010-2023 Mike Bostock |
| delaunator | 5.0.1 | Copyright (c) 2021, Mapbox |
| internmap | 2.0.3 | Copyright 2021 Mike Bostock |

```text
Permission to use, copy, modify, and/or distribute this software for any purpose
with or without fee is hereby granted, provided that the above copyright notice
and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS
OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER
TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF
THIS SOFTWARE.
```

d3-geo also includes code from GeographicLib:

```text
This license applies to GeographicLib, versions 1.12 and later.

Copyright 2008-2012 Charles Karney

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

d3-scale-chromatic also includes ColorBrewer color schemes:

```text
Apache-Style Software License for ColorBrewer software and ColorBrewer Color Schemes

Copyright 2002 Cynthia Brewer, Mark Harrower, and The Pennsylvania State University

Licensed under the Apache License, Version 2.0 (the "License"); you may not use
this file except in compliance with the License. You may obtain a copy of the
License at

http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software distributed
under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
CONDITIONS OF ANY KIND, either express or implied. See the License for the
specific language governing permissions and limitations under the License.
```

### BSD 3-Clause License

| Library | Version | Copyright |
| --- | --- | --- |
| d3-ease | 3.0.1 | Copyright 2010-2021 Mike Bostock; Copyright 2001 Robert Penner |
| d3-path | 1.0.9 | Copyright 2015-2016 Mike Bostock |
| d3-sankey | 0.12.3 | Copyright 2015, Mike Bostock |
| d3-shape | 1.3.7 | Copyright 2010-2015 Mike Bostock |

```text
All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

* Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.

* Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

* Neither the name of the author nor the names of contributors may be used to
  endorse or promote products derived from this software without specific prior
  written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### Public domain

robust-predicates 3.0.2 is released into the public domain under the [Unlicense](https://unlicense.org).

## Data

- AI model prices in `config/llm_pricing.yml` are refreshed from [LiteLLM](https://github.com/BerriAI/litellm)'s price list.
- U.S. tax and household spending figures in `config/us_*.yml` come from the sources named at the top of those files, including the Internal Revenue Service, the Tax Foundation and the Bureau of Labor Statistics.
