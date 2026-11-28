import fs from 'fs';
import path from 'path';
import { execSync } from 'child_process';
import { fileURLToPath } from 'url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const tempDir = path.join(process.env.TEMP || 'C:\\Windows\\Temp', 'physiotwin_doc_build');
if (fs.existsSync(tempDir)) {
  fs.rmSync(tempDir, { recursive: true, force: true });
}

const wordDir = path.join(tempDir, 'word');
const relsDir = path.join(tempDir, '_rels');
const docPropsDir = path.join(tempDir, 'docProps');
const wordRelsDir = path.join(wordDir, '_rels');

fs.mkdirSync(wordDir, { recursive: true });
fs.mkdirSync(relsDir, { recursive: true });
fs.mkdirSync(docPropsDir, { recursive: true });
fs.mkdirSync(wordRelsDir, { recursive: true });

// 1. [Content_Types].xml
const contentTypesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
  <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
</Types>`;
fs.writeFileSync(path.join(tempDir, '[Content_Types].xml'), contentTypesXml, 'utf8');

// 2. _rels/.rels
const dotRelsXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
</Relationships>`;
fs.writeFileSync(path.join(relsDir, '.rels'), dotRelsXml, 'utf8');

// 3. word/_rels/document.xml.rels
const wordRelsXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>`;
fs.writeFileSync(path.join(wordRelsDir, 'document.xml.rels'), wordRelsXml, 'utf8');

// 4. docProps/core.xml
const coreXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <dc:title>PhysioTwin: Project Technical Abstract</dc:title>
  <dc:subject>AI-Powered Biomechanical Digital Twin Framework for Multimodal Physical Health Monitoring</dc:subject>
  <dc:creator>PhysioTwin Research &amp; Engineering Team</dc:creator>
  <cp:keywords>Digital Twin, Computer Vision, MediaPipe, Biomechanics, Rehabilitation, LLM, Three.js, Health Monitoring</cp:keywords>
  <dc:description>Comprehensive technical abstract and system architecture specification for PhysioTwin.</dc:description>
  <cp:lastModifiedBy>PhysioTwin</cp:lastModifiedBy>
  <dcterms:created xsi:type="dcterms:W3CDTF">2026-10-30T12:00:00Z</dcterms:created>
  <dcterms:modified xsi:type="dcterms:W3CDTF">2026-10-30T12:00:00Z</dcterms:modified>
</cp:coreProperties>`;
fs.writeFileSync(path.join(docPropsDir, 'core.xml'), coreXml, 'utf8');

// 5. docProps/app.xml
const appXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">
  <Application>Microsoft Word</Application>
  <DocSecurity>0</DocSecurity>
  <Lines>24</Lines>
  <Paragraphs>18</Paragraphs>
  <Company>PhysioTwin</Company>
  <AppVersion>16.0000</AppVersion>
</Properties>`;
fs.writeFileSync(path.join(docPropsDir, 'app.xml'), appXml, 'utf8');

// 6. word/styles.xml
const stylesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>
        <w:sz w:val="22"/>
        <w:szCs w:val="22"/>
        <w:color w:val="1E293B"/>
        <w:lang w:val="en-US"/>
      </w:rPr>
    </w:rPrDefault>
    <w:pPrDefault>
      <w:pPr>
        <w:spacing w:after="140" w:line="276" w:lineRule="auto"/>
      </w:pPr>
    </w:pPrDefault>
  </w:docDefaults>

  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:qFormat/>
  </w:style>

  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:spacing w:before="0" w:after="160"/>
      <w:jc w:val="center"/>
    </w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/>
      <w:b/>
      <w:sz w:val="46"/>
      <w:color w:val="0F172A"/>
    </w:rPr>
  </w:style>

  <w:style w:type="paragraph" w:styleId="Subtitle">
    <w:name w:val="Subtitle"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:spacing w:before="0" w:after="280"/>
      <w:jc w:val="center"/>
    </w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/>
      <w:sz w:val="24"/>
      <w:color w:val="475569"/>
    </w:rPr>
  </w:style>

  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:next w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:keepNext/>
      <w:spacing w:before="360" w:after="140"/>
    </w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/>
      <w:b/>
      <w:sz w:val="32"/>
      <w:color w:val="0369A1"/>
    </w:rPr>
  </w:style>

  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:next w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:keepNext/>
      <w:spacing w:before="240" w:after="100"/>
    </w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="Segoe UI" w:hAnsi="Segoe UI"/>
      <w:b/>
      <w:sz w:val="26"/>
      <w:color w:val="0F766E"/>
    </w:rPr>
  </w:style>
</w:styles>`;
fs.writeFileSync(path.join(wordDir, 'styles.xml'), stylesXml, 'utf8');

// Helper XML generators
function p(text, options = {}) {
  const { bold = false, italic = false, size = null, color = null, align = 'left', spaceAfter = 140, spaceBefore = 0, style = null } = options;
  const pPrParts = [];
  if (style) pPrParts.push(`<w:pStyle w:val="${style}"/>`);
  if (align !== 'left') pPrParts.push(`<w:jc w:val="${align}"/>`);
  if (spaceBefore > 0 || spaceAfter > 0) {
    pPrParts.push(`<w:spacing w:before="${spaceBefore}" w:after="${spaceAfter}"/>`);
  }
  const pPr = pPrParts.length > 0 ? `<w:pPr>${pPrParts.join('')}</w:pPr>` : '';

  const rPrParts = [];
  if (bold) rPrParts.push('<w:b/>');
  if (italic) rPrParts.push('<w:i/>');
  if (size) rPrParts.push(`<w:sz w:val="${size}"/>`);
  if (color) rPrParts.push(`<w:color w:val="${color}"/>`);
  const rPr = rPrParts.length > 0 ? `<w:rPr>${rPrParts.join('')}</w:rPr>` : '';

  const escaped = String(text)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');

  return `<w:p>${pPr}<w:r>${rPr}<w:t xml:space="preserve">${escaped}</w:t></w:r></w:p>`;
}

function callout(title, body) {
  const titleEsc = title.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const bodyEsc = body.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  return `
  <w:tbl>
    <w:tblPr>
      <w:tblW w:w="5000" w:type="pct"/>
      <w:tblBorders>
        <w:top w:val="none"/>
        <w:left w:val="single" w:sz="36" w:space="0" w:color="0284C7"/>
        <w:bottom w:val="none"/>
        <w:right w:val="none"/>
      </w:tblBorders>
      <w:tblCellMar>
        <w:top w:w="160" w:type="dxa"/>
        <w:left w:w="240" w:type="dxa"/>
        <w:bottom w:w="160" w:type="dxa"/>
        <w:right w:w="240" w:type="dxa"/>
      </w:tblCellMar>
    </w:tblPr>
    <w:tr>
      <w:tc>
        <w:tcPr>
          <w:tcW w:w="5000" w:type="pct"/>
          <w:shd w:val="clear" w:color="auto" w:fill="F0F9FF"/>
        </w:tcPr>
        <w:p>
          <w:pPr><w:spacing w:before="0" w:after="80"/></w:pPr>
          <w:r><w:rPr><w:b/><w:color w:val="0369A1"/><w:sz w:val="24"/></w:rPr><w:t>${titleEsc}</w:t></w:r>
        </w:p>
        <w:p>
          <w:pPr><w:spacing w:before="0" w:after="0"/><w:jc w:val="both"/></w:pPr>
          <w:r><w:rPr><w:i/><w:color w:val="1E293B"/><w:sz w:val="22"/></w:rPr><w:t xml:space="preserve">${bodyEsc}</w:t></w:r>
        </w:p>
      </w:tc>
    </w:tr>
  </w:tbl>
  <w:p><w:pPr><w:spacing w:before="0" w:after="160"/></w:pPr></w:p>`;
}

function table(headers, rows) {
  let xml = `
  <w:tbl>
    <w:tblPr>
      <w:tblW w:w="5000" w:type="pct"/>
      <w:tblBorders>
        <w:top w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>
        <w:left w:val="none"/>
        <w:bottom w:val="single" w:sz="12" w:space="0" w:color="94A3B8"/>
        <w:right w:val="none"/>
        <w:insideH w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>
        <w:insideV w:val="none"/>
      </w:tblBorders>
      <w:tblCellMar>
        <w:top w:w="140" w:type="dxa"/>
        <w:left w:w="160" w:type="dxa"/>
        <w:bottom w:w="140" w:type="dxa"/>
        <w:right w:w="160" w:type="dxa"/>
      </w:tblCellMar>
    </w:tblPr>`;

  // Headers
  xml += `<w:tr><w:trPr><w:tblHeader/></w:trPr>`;
  headers.forEach((h) => {
    const esc = h.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    xml += `
    <w:tc>
      <w:tcPr>
        <w:shd w:val="clear" w:color="auto" w:fill="0F172A"/>
      </w:tcPr>
      <w:p>
        <w:pPr><w:spacing w:before="60" w:after="60"/></w:pPr>
        <w:r><w:rPr><w:b/><w:color w:val="FFFFFF"/><w:sz w:val="21"/></w:rPr><w:t>${esc}</w:t></w:r>
      </w:p>
    </w:tc>`;
  });
  xml += `</w:tr>`;

  // Rows
  rows.forEach((r, idx) => {
    const bg = idx % 2 === 0 ? 'F8FAFC' : 'FFFFFF';
    xml += `<w:tr>`;
    r.forEach((cell, cellIdx) => {
      const esc = cell.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
      const isBold = cellIdx === 0;
      xml += `
      <w:tc>
        <w:tcPr>
          <w:shd w:val="clear" w:color="auto" w:fill="${bg}"/>
        </w:tcPr>
        <w:p>
          <w:pPr><w:spacing w:before="60" w:after="60"/></w:pPr>
          <w:r><w:rPr>${isBold ? '<w:b/>' : ''}<w:color w:val="1E293B"/><w:sz w:val="20"/></w:rPr><w:t>${esc}</w:t></w:r>
        </w:p>
      </w:tc>`;
    });
    xml += `</w:tr>`;
  });

  xml += `</w:tbl><w:p><w:pPr><w:spacing w:before="0" w:after="200"/></w:pPr></w:p>`;
  return xml;
}

function divider() {
  return `
  <w:p>
    <w:pPr>
      <w:pBdr>
        <w:bottom w:val="single" w:sz="12" w:space="8" w:color="0284C7"/>
      </w:pBdr>
      <w:spacing w:before="120" w:after="240"/>
    </w:pPr>
  </w:p>`;
}

// Build the body of document.xml
let body = '';

// Document Title & Subtitle
body += p('PhysioTwin', { style: 'Title' });
body += p('An AI-Powered Biomechanical Digital Twin Framework for Multimodal Physical Health Monitoring, Predictive Injury Analytics, and Rehabilitative Guidance', { style: 'Subtitle' });
body += p('Technical Project Abstract & System Specification Document · Version 1.0', { align: 'center', italic: true, size: 20, color: '64748B', spaceAfter: 200 });

body += divider();

// Executive Abstract (Callout Box)
const executiveAbstract = `PhysioTwin is an end-to-end cyber-physical digital twin platform that transforms conventional rehabilitation and physical health tracking into an intelligent, continuous, and predictive paradigm. Traditional physical assessment methodologies rely on episodic clinical visits, expensive laboratory-grade motion capture rigs, or intrusive wearable hardware that encumbers natural movement. PhysioTwin bridges this gap by engineering a zero-wearable, privacy-preserving, edge-computed biomechanical twin. Operating via a standard single-lens RGB webcam in the browser, client-side WebAssembly-accelerated computer vision (MediaPipe Pose) tracks 33 anatomical landmarks in real time, calculating joint kinematics, Range of Motion (ROM), bilateral symmetry, and postural stability indices without streaming video frames to external servers. This kinematic baseline is synergistically fused with synthetic/IoT physiological telemetry (heart rate, SpO2, skin temperature, 3-axis IMU) and external fitness aggregators (Strava, Google Health Connect, Hevy, Nutritionix) into a multi-dimensional physical capability matrix.

A high-fidelity Three.js WebGL anatomical avatar mirrors the user in 3D, rendering real-time vertex-level thermal strain heatmaps across ten key musculoskeletal zones (cervical spine, lumbar, bilateral shoulders, hips, knees, and ankles) to alert users to localized overuse risks before injury manifests. Driving the cognitive layer, an LLM clinical intelligence engine powered by Groq LLaMA 3.1 synthesizes longitudinal trends, automated change-point detections, and weekly clinical briefings, while a "What-If" kinetic simulation engine projects future capability depletion and recovery requirements. Developed as a cross-platform progressive application (React 19, FastAPI, SQLite, Capacitor Android), PhysioTwin establishes an accessible, clinical-grade digital twin architecture capable of democratizing physical therapy, athletic conditioning, and preventative musculoskeletal health.`;

body += callout('EXECUTIVE ABSTRACT', executiveAbstract);

// Section 1: Problem Formulation & Motivation
body += p('1. Problem Formulation & Motivation', { style: 'Heading1' });
body += p(
  'Musculoskeletal disorders and physical injuries represent one of the leading global causes of long-term disability, rehabilitation expenditure, and athletic downtime. Despite significant advancements in medical sciences, conventional physical rehabilitation and movement assessment suffer from four fundamental limitations: (1) episodic observation where patients are evaluated once every several weeks, obscuring intermediate compensatory patterns; (2) reliance on subjective manual goniometry and visual inspections prone to inter-clinician variance; (3) prohibitive costs and environmental restrictions associated with multi-camera optical motion capture (e.g., Vicon) and tethered electromyography; and (4) siloed health data where cardiovascular vitals, dietary nutrition, workout strains, and kinematic motion live in disconnected silos. There is an urgent imperative for an integrated, real-time, zero-wearable "Digital Twin" that bridges biomechanics, physiology, and predictive artificial intelligence.',
  { align: 'both' }
);

// Section 2: Core Architectural Framework
body += p('2. Core Architectural Framework', { style: 'Heading1' });
body += p(
  'PhysioTwin orchestrates a distributed, privacy-first cyber-physical architecture organized into four interdependent operational tiers:',
  { align: 'both' }
);

body += p('• Edge Computer Vision & Biomechanics: Executes client-side 33-point landmarking through MediaPipe Pose running in WebAssembly. Raw video frames never traverse the network; only extracted mathematical vectors (quaternions, joint angles, ROM, center-of-mass sway) are logged.', { spaceAfter: 80 });
body += p('• Multimodal Ingestion & Telemetry Fusion: Ingests real-time synthetic or hardware-driven IoT streams (photoplethysmography, pulse oximetry, thermometry, 3-axis IMU) and fuses them with external APIs (Strava telemetry, Google Health Connect, Hevy workout volume, Nutritionix macronutrients).', { spaceAfter: 80 });
body += p('• Interactive 3D Digital Twin & Thermal Heatmaps: Utilizes Three.js / WebGL shaders to project computed musculoskeletal strain vectors onto a 3D anatomical mesh, dynamically color-coding ten distinct joint zones from green (optimal) to red (elevated overuse risk).', { spaceAfter: 80 });
body += p('• Cognitive AI & Predictive Simulation Layer: Employs Groq-accelerated LLaMA 3.1 to generate clinical deep insights, compensatory detection warnings, automated weekly patient letters, and a conversational twin chat, alongside a "What-If" fatigue simulator.', { spaceAfter: 160 });

// System Specification Table
body += p('Key System Specifications & Component Matrix', { style: 'Heading2' });
const tableHeaders = ['System Tier', 'Technology / Stack', 'Primary Functional Responsibility'];
const tableRows = [
  ['Edge Motion Capture', 'MediaPipe Pose (WASM), OpenCV, WebRTC', '33-point real-time 3D landmarking, joint ROM, bilateral symmetry calculation, zero video streaming'],
  ['Digital Twin 3D Mesh', 'Three.js, React Three Fiber, GLTF/GLB', 'Interactive anatomical avatar rendering, per-vertex risk heatmap shader, posture deflection cues'],
  ['Multi-Sensor Fusion', 'FastAPI, Pydantic v2, SQLite, SQLAlchemy', 'Dynamic synthesis of kinematic scores, heart rate, SpO2, skin temperature, and IMU data'],
  ['External Ecosystem', 'Strava API, Google Health Connect, Capacitor', 'Ingestion of running GPS, workout strain loads (Hevy), caloric intake, and native mobile vitals'],
  ['Clinical LLM Engine', 'Groq Cloud (LLaMA 3.1 8B Instant)', 'Automated weekly progress briefings, clinical biomechanical diagnostics, conversational twin'],
  ['Predictive Simulator', 'Kinematic Modeling & Reserve Algorithms', 'Forecasts acute recovery cost, capability depletion, and post-activity risk across customizable scenarios'],
  ['Client Architecture', 'React 19, Vite, Tailwind CSS v4, PWA', 'Ultra-responsive frontend UI, offline-first progressive web app capabilities, mobile Android packaging']
];
body += table(tableHeaders, tableRows);

// Section 3: Edge Kinematic Intelligence
body += p('3. Edge Kinematics & Privacy-Preserving Vision', { style: 'Heading1' });
body += p(
  'A core hallmark of PhysioTwin is its uncompromising stance on patient biometric privacy. In contrast to cloud-reliant computer vision systems that stream sensitive camera feeds over the internet, PhysioTwin processes all video frames locally within the user’s browser via WebAssembly-compiled neural models. The system evaluates specialized functional rehabilitation tasks, including Sit-to-Stand, Deep Squat, Standing Postural Equilibrium, and Single-Leg Balance. Real-time algorithms compute: (1) Angle trajectories across hips, knees, elbows, and cervical-thoracic junctions; (2) Range of Motion (ROM) in degrees with peak-velocity timestamps; (3) Bilateral Symmetry ratios assessing unilateral favoritism; and (4) Postural Sway & Stability deviations using center-of-mass projection.',
  { align: 'both' }
);

// Section 4: Longitudinal Capability Profiling & Risk Heatmaps
body += p('4. Longitudinal Capability Profiling & Musculoskeletal Heatmaps', { style: 'Heading1' });
body += p(
  'PhysioTwin transforms raw kinematic and physiological sessions into a standardized, holistic Physical Capability Profile defined by six normalized indices (0–100): Mobility, Postural Stability, Movement Quality, Cardiovascular Conditioning, Systemic Recovery, and Capability Reserve. A specialized Statistical Change-Point Detection algorithm continuously screens session histories to flag subtle acute deteriorations or plateaus, signaling overtraining or reinjury before clinical symptoms escalate.',
  { align: 'both' }
);
body += p(
  'These metrics map dynamically to a 3D digital twin body mesh. Each anatomical region (lumbar, cervical, left/right shoulder, hip, knee, and ankle) is assigned an active risk coefficient (0–100%) computed from angular deviation, movement speed, past injury records, and external training volume. Users immediately visualize which muscular groups are overtaxed, empowering informed rest cycles and targeted rehabilitation.',
  { align: 'both' }
);

// Section 5: Generative AI & Predictive "What-If" Simulation
body += p('5. Generative AI Intelligence & Predictive Simulation', { style: 'Heading1' });
body += p(
  'The platform bridges human-in-the-loop engagement through high-speed Large Language Model inference via Groq LLaMA 3.1. The AI engine parses longitudinal capability profiles, recent change points, and lifestyle metrics to formulate empathetically phrased weekly health letters and clinical-grade biomechanical reports structured with: (a) Biomechanical Performance Summaries, (b) Asymmetry & Imbalance Diagnostics, (c) Kinematic Risk Factors, and (d) Prescriptive Corrective Protocols.',
  { align: 'both' }
);
body += p(
  'Furthermore, the integrated "What-If" Simulator acts as a kinetic testing ground. Users simulate planned activities (e.g., 45-minute high-intensity running or heavy squat session) before stepping onto the field. The simulation algorithm calculates the physiological and biomechanical cost, projecting the post-activity capability reserve and advising whether the session exceeds the user’s safe recovery boundary.',
  { align: 'both' }
);

// Section 6: Key Project Innovations & Impact
body += p('6. Key Innovations & Societal Impact', { style: 'Heading1' });
body += p('• Zero-Cost, Universal Accessibility: Eliminates expensive clinical sensor rigs, empowering anyone with a smartphone or laptop camera to receive clinical-grade biomechanical analysis.', { spaceAfter: 80 });
body += p('• Strict Privacy Architecture: No video or sensitive facial imagery is transmitted or stored, ensuring complete HIPAA/GDPR alignment for telerehabilitation.', { spaceAfter: 80 });
body += p('• Real-Time Visual Biofeedback: 3D anatomical heatmaps translate abstract biomechanical statistics into intuitive, actionable visual indicators.', { spaceAfter: 80 });
body += p('• Holistic Multimodal Synergy: Combines kinetic motion capture with real-world fitness aggregators, vital telemetry, and conversational intelligence.', { spaceAfter: 160 });

// Section 7: Conclusion & Future Scope
body += p('7. Conclusion & Future Roadmap', { style: 'Heading1' });
body += p(
  'PhysioTwin demonstrates the viability of modern web technologies, edge artificial intelligence, and digital twin paradigms in continuous musculoskeletal healthcare. By democratizing real-time movement analysis, predictive injury prevention, and personalized AI rehabilitation coaching, the platform bridges the divide between isolated clinical visits and daily life. Ongoing work involves clinical validation trials with licensed physiotherapists, multi-camera synchronized triangulation, and edge federated learning models to continuously enhance diagnostic accuracy without centralizing patient data.',
  { align: 'both' }
);

// Keywords Box
body += divider();
body += p('Index Terms & Keywords', { bold: true, color: '0F172A', size: 22, spaceAfter: 80 });
body += p('Digital Twin, Computer Vision, MediaPipe Pose, Biomechanics, Telerehabilitation, Musculoskeletal Overuse Risk, Edge AI, Three.js 3D Heatmaps, Large Language Models (LLMs), Sensor Fusion, Predictive Kinetic Simulation, FastAPI, React 19.', { italic: true, color: '475569', size: 20, spaceAfter: 200 });

// Page Section Properties (standard 1-inch margins, Letter size)
const sectPr = `
  <w:sectPr>
    <w:pgSz w:w="12240" w:h="15840"/>
    <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>
    <w:cols w:space="720"/>
    <w:docGrid w:linePitch="360"/>
  </w:sectPr>`;

const documentXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
            xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"
            xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
            xmlns:w10="urn:schemas-microsoft-com:office:word">
  <w:body>
    ${body}
    ${sectPr}
  </w:body>
</w:document>`;

fs.writeFileSync(path.join(wordDir, 'document.xml'), documentXml, 'utf8');

// Use PowerShell's System.IO.Compression.ZipFile to create the docx
const outputDocx = path.resolve(__dirname, 'PhysioTwin_Project_Abstract.docx');
if (fs.existsSync(outputDocx)) {
  fs.unlinkSync(outputDocx);
}

const psScript = `
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory("${tempDir.replace(/\\/g, '\\\\')}", "${outputDocx.replace(/\\/g, '\\\\')}")
`;

const psScriptPath = path.join(tempDir, 'pack.ps1');
fs.writeFileSync(psScriptPath, psScript, 'utf8');

try {
  execSync(`powershell -ExecutionPolicy Bypass -File "${psScriptPath}"`, { stdio: 'inherit' });
  const stat = fs.statSync(outputDocx);
  console.log(`\nSuccessfully created Word file: ${outputDocx} (${stat.size} bytes)`);
} catch (e) {
  console.error('Packaging failed:', e);
  process.exit(1);
} finally {
  fs.rmSync(tempDir, { recursive: true, force: true });
}

