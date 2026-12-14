-- Additive Event Revelation schema. Does not activate game phases.
CREATE TABLE public.stat_event_definitions (
 code text PRIMARY KEY, kind text NOT NULL CHECK(kind IN ('blessing','crisis','achievement')),
 tier text NOT NULL CHECK(tier IN ('minor','major','special')),
 indicator text CHECK(indicator IN ('capital','trust','integrity','wisdom','impact')),
 threshold numeric NOT NULL CHECK(threshold BETWEEN 1 AND 100), title text NOT NULL, narrative text NOT NULL, reference text NOT NULL,
 capital_delta integer NOT NULL DEFAULT 0, trust_delta integer NOT NULL DEFAULT 0, integrity_delta integer NOT NULL DEFAULT 0, wisdom_delta integer NOT NULL DEFAULT 0, impact_delta integer NOT NULL DEFAULT 0,
 loss_reduction_pct integer NOT NULL DEFAULT 0 CHECK(loss_reduction_pct IN (0,25,50)), loss_cap integer CHECK(loss_cap BETWEEN 0 AND 100),
 CHECK((kind='achievement' AND tier='special' AND indicator IS NULL) OR (kind IN ('blessing','crisis') AND tier IN ('minor','major') AND indicator IS NOT NULL)), UNIQUE(kind,tier,indicator));
CREATE TABLE public.round_event_batches (
 session_round_id uuid PRIMARY KEY REFERENCES public.session_rounds(id), status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','applied')),
 evaluated_at timestamptz NOT NULL DEFAULT now(), applied_at timestamptz, CHECK((status='applied')=(applied_at IS NOT NULL)));
CREATE TABLE public.player_stat_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), session_round_id uuid NOT NULL REFERENCES public.round_event_batches(session_round_id), player_id uuid NOT NULL REFERENCES public.players(id),
 event_code text NOT NULL REFERENCES public.stat_event_definitions(code), event_snapshot jsonb NOT NULL CHECK(jsonb_typeof(event_snapshot)='object'), qualification_stats jsonb NOT NULL CHECK(jsonb_typeof(qualification_stats)='object'),
 applied_delta jsonb CHECK(jsonb_typeof(applied_delta)='object'), applied_at timestamptz, UNIQUE(player_id,event_code), CHECK((applied_at IS NULL)=(applied_delta IS NULL)));
CREATE INDEX player_stat_events_round_idx ON public.player_stat_events(session_round_id);
CREATE TABLE public.player_event_transactions (
 session_round_id uuid NOT NULL REFERENCES public.round_event_batches(session_round_id), player_id uuid NOT NULL REFERENCES public.players(id),
 stats_before jsonb NOT NULL CHECK(jsonb_typeof(stats_before)='object'), stats_after jsonb NOT NULL CHECK(jsonb_typeof(stats_after)='object'),
 applied_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(session_round_id,player_id));
CREATE TABLE public.player_event_effects (
 event_id uuid PRIMARY KEY REFERENCES public.player_stat_events(id), target_round_no integer NOT NULL CHECK(target_round_no>0), loss_reduction_pct integer NOT NULL DEFAULT 0 CHECK(loss_reduction_pct IN (0,25,50)),
 loss_cap integer CHECK(loss_cap BETWEEN 0 AND 100), status text NOT NULL DEFAULT 'scheduled' CHECK(status IN ('scheduled','consumed','expired')), consumed_at timestamptz,
 CHECK(loss_reduction_pct>0 OR loss_cap IS NOT NULL), CHECK((status='consumed')=(consumed_at IS NOT NULL)));
ALTER TABLE public.stat_event_definitions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stat_event_definitions FROM PUBLIC, anon, authenticated;
ALTER TABLE public.round_event_batches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.round_event_batches FROM PUBLIC, anon, authenticated;
ALTER TABLE public.player_stat_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_stat_events FROM PUBLIC, anon, authenticated;
ALTER TABLE public.player_event_transactions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_event_transactions FROM PUBLIC, anon, authenticated;
ALTER TABLE public.player_event_effects ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_event_effects FROM PUBLIC, anon, authenticated;
INSERT INTO public.stat_event_definitions(code,kind,tier,indicator,threshold,title,narrative,reference,capital_delta,trust_delta,integrity_delta,wisdom_delta,impact_delta,loss_reduction_pct,loss_cap) VALUES
('capital_blessing_minor','blessing','minor','capital',80,'Investment Opportunity','Cadangan keuangan yang sehat membuka akses kolaborasi.','Amsal 21:5',0,0,0,0,5,0,NULL),
('capital_blessing_major','blessing','major','capital',90,'Growth Partnership','Mitra menawarkan kolaborasi besar.','Amsal 21:5',0,0,0,0,10,0,NULL),
('capital_crisis_minor','crisis','minor','capital',25,'Cash Flow Warning','Biaya operasional mulai tertunda.','Lukas 14:28',0,-3,0,0,-5,0,NULL),
('capital_crisis_major','crisis','major','capital',15,'Financial Distress','Perusahaan kesulitan membayar biaya operasional.','Lukas 14:28',0,-5,0,0,-10,0,NULL),
('trust_blessing_minor','blessing','minor','trust',80,'Customer Loyalty','Pelanggan lama kembali membeli tanpa biaya pemasaran.','Amsal 22:1',5,0,0,0,0,0,NULL),
('trust_blessing_major','blessing','major','trust',90,'The Power of Reputation','Pelanggan merekomendasikan perusahaanmu kepada jaringan bisnis mereka.','Amsal 22:1',15,0,0,0,0,0,NULL),
('trust_crisis_minor','crisis','minor','trust',25,'Customer Complaint','Pelanggan meragukan layanan dan membatalkan pesanan.','Amsal 22:1',-5,0,0,0,0,0,NULL),
('trust_crisis_major','crisis','major','trust',15,'Customer Exodus','Pelanggan beralih ke kompetitor.','Amsal 22:1',-10,0,0,0,-5,0,NULL),
('integrity_blessing_minor','blessing','minor','integrity',80,'The Trusted Contract','Pelanggan mempercayakan kontrak baru karena reputasi kejujuranmu.','Amsal 28:20',10,0,0,0,0,0,NULL),
('integrity_blessing_major','blessing','major','integrity',90,'The Unexpected Project','Pengusaha mempercayakan proyek besar karena integritasmu.','Amsal 28:20',20,0,0,0,0,0,NULL),
('integrity_crisis_minor','crisis','minor','integrity',25,'The Integrity Audit','Praktik bisnis mulai dipertanyakan.','Amsal 10:9',-5,-5,0,0,0,0,NULL),
('integrity_crisis_major','crisis','major','integrity',15,'The Reputation Scandal','Praktik tidak jujur terungkap dan kontrak dibatalkan.','Amsal 10:9',-10,-10,0,0,0,0,NULL),
('wisdom_blessing_minor','blessing','minor','wisdom',80,'Risk Anticipation','Kemampuan membaca situasi mengurangi kerugian Capital dan Impact ronde berikutnya.','Amsal 22:3',0,0,0,0,0,25,NULL),
('wisdom_blessing_major','blessing','major','wisdom',90,'Strategic Foresight','Pengalaman dan kebijaksanaan mengurangi kerugian Capital dan Impact ronde berikutnya.','Amsal 22:3',0,0,0,0,0,50,NULL),
('wisdom_crisis_minor','crisis','minor','wisdom',25,'Poor Planning','Perencanaan kurang matang menyebabkan biaya tambahan.','Amsal 22:3',-5,0,0,0,0,0,NULL),
('wisdom_crisis_major','crisis','major','wisdom',15,'Strategic Disaster','Kesalahan membaca situasi menyebabkan proyek gagal.','Amsal 22:3',-10,-5,0,0,0,0,NULL),
('impact_blessing_minor','blessing','minor','impact',80,'Community Support','Orang yang menerima manfaat bisnismu memberi dukungan.','Galatia 6:9',0,5,0,0,0,0,NULL),
('impact_blessing_major','blessing','major','impact',90,'The Ripple Effect','Komunitas menawarkan bantuan dan jaringan kolaborasi.','Galatia 6:9',10,10,0,0,0,0,NULL),
('impact_crisis_minor','crisis','minor','impact',25,'Community Doubt','Sebagian mitra mengurangi dukungan.','Filipi 2:4',-5,-3,0,0,0,0,NULL),
('impact_crisis_major','crisis','major','impact',15,'Community Abandonment','Komunitas menarik dukungan karena manfaat bisnis tidak dirasakan.','Filipi 2:4',-10,-5,0,0,0,0,NULL),
('kingdom_legacy','achievement','special',NULL,91,'Kingdom Legacy','Kelima indikator menunjukkan keseimbangan; kerugian per stat pada keputusan berikutnya dibatasi 5.','Matius 6:33',0,0,0,0,0,0,5);
