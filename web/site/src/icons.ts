import {
  AirVent, Armchair, ArrowLeft, ArrowLeftRight, ArrowRight, ArrowUpDown, Bath, BedDouble, Blocks, BookOpen, Box, Brush, Building2, Camera,
  Cctv, Check, ChevronDown, ChevronLeft, ChevronRight, ChevronUp, CircleAlert, CircleCheck, CircleHelp, CirclePlus, CloudUpload, Code, Columns3, Copy, CopyPlus, Cuboid,
  DoorOpen, Download, Droplet, Ellipsis, Eraser, ExternalLink, Eye, EyeOff, FileDown, FileImage, FileSpreadsheet, FileText,
  Flame, Folder, FolderPlus, Grid3x3, Hammer, Hand, Image, Info, Languages, Layers, LayoutGrid, Lightbulb, Link, List, ListChecks, Magnet, Maximize,
  MessageSquareWarning, Minus, MousePointer2, Move, Move3d, Network, Package, PaintRoller, PanelsTopLeft, Pencil, PencilRuler, Plug, Plus, Printer, Redo2, RotateCcw, RotateCw, Route,
  Ruler, Save, Scan, ScanLine, Search, Settings2, Share, SlidersHorizontal, Smartphone, Sofa, Sparkles, SquareDashedMousePointer, StickyNote, Table2, ToggleLeft, Trash2, TriangleAlert, Type, Undo2, Upload,
  WandSparkles, Waypoints, Wifi, Wrench, X, Zap, ZoomIn, ZoomOut, Spline, Grid2x2, Pipette, Unlink, ScanSearch, Scissors, Clipboard, SquareCheck, CornerDownRight, RectangleHorizontal, Circle, Crosshair, ScanEye, Merge, FlipVertical2, ArrowUp, Sun, Moon, LampCeiling, Gauge, LibraryBig, Footprints, LightbulbOff, Thermometer, Power,
} from 'lucide'

type IconNode = [string, Record<string, string | number>][]

const table = {
  airvent: AirVent, armchair: Armchair, left: ArrowLeft, length: ArrowLeftRight, right: ArrowRight, height: ArrowUpDown, bath: Bath, bed: BedDouble, blocks: Blocks,
  book: BookOpen, box: Box, brush: Brush, building: Building2, camera: Camera, cctv: Cctv, check: Check, down: ChevronDown, chevronLeft: ChevronLeft,
  chevronRight: ChevronRight, up: ChevronUp, alert: CircleAlert, ok: CircleCheck, help: CircleHelp, plusCircle: CirclePlus, cloud: CloudUpload, code: Code, thickness: Columns3, copy: Copy,
  duplicate: CopyPlus, cube: Cuboid, door: DoorOpen, download: Download, drop: Droplet, more: Ellipsis, eraser: Eraser, external: ExternalLink, eye: Eye, eyeOff: EyeOff,
  file: FileDown, fileImage: FileImage, sheet: FileSpreadsheet, fileText: FileText, flame: Flame, folder: Folder, folderPlus: FolderPlus, grid: Grid3x3, hammer: Hammer,
  hand: Hand, image: Image, info: Info, language: Languages, layers: Layers, panel: LayoutGrid, light: Lightbulb, link: Link, list: List, checklist: ListChecks, magnet: Magnet,
  fit: Maximize, feedback: MessageSquareWarning, minus: Minus, pointer: MousePointer2, move: Move, move3d: Move3d, network: Network, package: Package, paint: PaintRoller,
  windows: PanelsTopLeft, pencil: Pencil, draw: PencilRuler, plug: Plug, plus: Plus, print: Printer, redo: Redo2, rotateLeft: RotateCcw, rotate: RotateCw, route: Route, ruler: Ruler,
  save: Save, scan: Scan, scanLine: ScanLine, search: Search, settings: Settings2, share: Share, sliders: SlidersHorizontal, phone: Smartphone, sofa: Sofa,
  sparkles: Sparkles, selectBox: SquareDashedMousePointer, note: StickyNote, table: Table2, toggle: ToggleLeft, trash: Trash2, warning: TriangleAlert, text: Type, undo: Undo2, upload: Upload,
  wand: WandSparkles, waypoints: Waypoints, wifi: Wifi, wrench: Wrench, close: X, zap: Zap, zoomIn: ZoomIn, zoomOut: ZoomOut, spline: Spline, window: Grid2x2, color: Pipette, unlink: Unlink,
  find: ScanSearch, cut: Scissors, paste: Clipboard, square: SquareCheck, corner: CornerDownRight, rect: RectangleHorizontal, circle: Circle, target: Crosshair,
  only: ScanEye, sun: Sun, moon: Moon, lamp: LampCeiling, gauge: Gauge, library: LibraryBig, walk: Footprints, lightOff: LightbulbOff, warmth: Thermometer, power: Power, merge: Merge, flip: FlipVertical2, climb: ArrowUp, stairs: [['path', { d: 'M3 20h18V4h-4.5v4H12v4H7.5v4H3z' }]],
} as unknown as Record<string, IconNode>

export type IconName = keyof typeof table
export const iconNode = (name: string): IconNode => table[name] ?? table.box

/** Icons of the trades and runs (the app uses Apple's own symbols) */
export const tradeIcon: Record<string, string> = { electrical: 'zap', plumbing: 'drop', finishes: 'paint', carpentry: 'door', furniture: 'sofa' }
export const kindIcon: Record<string, string> = {
  manual: 'hand', lighting: 'light', lightingChain: 'light', switchFeed: 'toggle', sockets: 'plug', appliance: 'airvent', applianceFeed: 'airvent',
  homeRun: 'panel', data: 'network', water: 'drop', drain: 'bath',
}
