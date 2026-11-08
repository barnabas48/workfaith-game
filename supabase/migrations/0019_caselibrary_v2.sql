-- ============================================================================
-- WORK & FAITH — Migration 0019: Case Library v2 (pilot 10 kasus)
-- Sumber kebenaran: developer/workfaith_caselibrary_update.md (Pilot 1.0)
-- Perubahan model vs 0007 (disetujui):
--   1) Capital menjadi FLAT delta (-15..+15, clamp 0-100).
--      Kolom baru case_decisions.capital_delta. capital_percent tetap ada
--      untuk riwayat (skipang lama dipakai hanya bila capital_delta null).
--   2) Trust = 0 FATAL: eliminasi bila mana-pun dari 5 indikator mencapai 0.
--   3) Seed 10 kasus baru (CASE-01..CASE-10) + soft-retire kasus WF-%.
-- Sesi lama tidak tersentuh (score_transactions sudah menyimpan hasil era
-- rumus masing-masing).
-- Jalankan: 3 Run terpisah (drop, paste, notify).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) kolom capital_delta (nullable — baris legacy tetap terbaca)
-- ---------------------------------------------------------------------------
alter table public.case_decisions
  add column if not exists capital_delta numeric;

-- ---------------------------------------------------------------------------
-- 2) __apply_round_consequences v2 — capital flat + trust fatal
-- ---------------------------------------------------------------------------
drop function if exists public.__apply_round_consequences(uuid, integer);

create function public.__apply_round_consequences(
  p_session_id uuid,
  p_round_no   integer
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_round     public.session_rounds;
  rec         record;
  v_key       text;
  v_cap_after   numeric;
  v_trust_after numeric;
  v_int_after   numeric;
  v_wis_after   numeric;
  v_imp_after   numeric;
  v_elim_now    boolean;
  v_scored      integer := 0;
  v_new_elim    text[]  := '{}'::text[];
begin
  select * into v_round
  from public.session_rounds
  where session_id = p_session_id and round_no = p_round_no;

  if v_round is null then
    return json_build_object('ok', false, 'error', 'Ronde tidak ditemukan.', 'code', 'round_missing');
  end if;

  for rec in
    select pd.player_id,
           pd.option_code,
           cd.id              as case_decision_id,
           cd.capital_percent,
           cd.capital_delta,
           cd.trust_delta,
           cd.integrity_delta,
           cd.wisdom_delta,
           cd.impact_delta,
           ps.capital         as cap_before,
           ps.trust           as trust_before,
           ps.integrity       as int_before,
           ps.wisdom          as wis_before,
           ps.impact          as imp_before,
           pl.is_eliminated   as was_eliminated,
           pl.nickname
    from public.player_decisions pd
    join public.case_decisions cd
      on cd.case_id = v_round.case_id and cd.option_code = pd.option_code
    join public.player_stats ps on ps.player_id = pd.player_id
    join public.players pl on pl.id = pd.player_id
    where pd.session_round_id = v_round.id
  loop
    v_key := p_session_id::text || ':' || p_round_no::text || ':' || rec.player_id::text;

    -- idempotensi: pemain ini sudah dihitung untuk ronde ini
    if exists (select 1 from public.score_transactions st where st.transaction_key = v_key) then
      continue;
    end if;

    -- v2: capital FLAT bila capital_delta tersedia; fallback ke model persen
    -- untuk baris legacy (kasus WF-% era 0001-0018) agar tetap konsisten.
    if rec.capital_delta is not null then
      v_cap_after := least(100, greatest(0, rec.cap_before + rec.capital_delta));
    else
      v_cap_after := greatest(0, round(rec.cap_before * (1 + rec.capital_percent / 100.0), 2));
    end if;

    -- trust/integritas/wisdom/impact: clamp 0-100 (rule: nilai_baru = clamp)
    v_trust_after := least(100, greatest(0, rec.trust_before + rec.trust_delta));
    v_int_after   := least(100, greatest(0, rec.int_before + rec.integrity_delta));
    v_wis_after   := least(100, greatest(0, rec.wis_before + rec.wisdom_delta));
    v_imp_after   := least(100, greatest(0, rec.imp_before + rec.impact_delta));

    -- v2: Trust ikut FATAL — eliminasi bila salah satu dari 5 indikator = 0
    v_elim_now :=
      v_cap_after <= 0 or v_trust_after <= 0 or v_int_after <= 0
      or v_wis_after <= 0 or v_imp_after <= 0;

    insert into public.score_transactions (
      transaction_key, player_id, session_round_id, case_decision_id, option_code,
      capital_before, capital_percent, capital_after,
      trust_before, trust_delta, trust_after,
      integrity_before, integrity_delta, integrity_after,
      wisdom_before, wisdom_delta, wisdom_after,
      impact_before, impact_delta, impact_after,
      trigger_source
    ) values (
      v_key, rec.player_id, v_round.id, rec.case_decision_id, rec.option_code,
      rec.cap_before, rec.capital_percent, v_cap_after,
      rec.trust_before, rec.trust_delta, v_trust_after,
      rec.int_before, rec.integrity_delta, v_int_after,
      rec.wis_before, rec.wisdom_delta, v_wis_after,
      rec.imp_before, rec.impact_delta, v_imp_after,
      'db_function'
    );

    update public.player_stats
    set capital       = v_cap_after,
        trust         = v_trust_after,
        integrity     = v_int_after,
        wisdom        = v_wis_after,
        impact        = v_imp_after,
        eliminated_at = case when v_elim_now then coalesce(eliminated_at, now()) else eliminated_at end,
        updated_at    = now()
    where player_id = rec.player_id;

    update public.players
    set is_eliminated = is_eliminated or v_elim_now
    where id = rec.player_id;

    if v_elim_now and not rec.was_eliminated then
      v_new_elim := array_append(v_new_elim, rec.nickname);
      insert into public.game_events (session_id, player_id, round_no, event_type, payload)
      values (p_session_id, rec.player_id, p_round_no, 'player.eliminated',
              jsonb_build_object('nickname', rec.nickname));
    end if;

    v_scored := v_scored + 1;
  end loop;

  if v_scored > 0 then
    insert into public.game_events (session_id, round_no, event_type, payload)
    values (p_session_id, p_round_no, 'consequence.applied',
            jsonb_build_object(
              'scored', v_scored,
              'newly_eliminated', to_jsonb(v_new_elim),
              'eliminated_count', coalesce(array_length(v_new_elim, 1), 0)));
  end if;

  return json_build_object(
    'ok', true,
    'scored', v_scored,
    'newly_eliminated_count', coalesce(array_length(v_new_elim, 1), 0)
  );
end;
$$;

revoke execute on function public.__apply_round_consequences(uuid, integer) from public;

-- ---------------------------------------------------------------------------
-- 3) seed 10 kasus pilot (sumber: case library update 1.0) — idempoten
-- ---------------------------------------------------------------------------
insert into public.cases (id, category, title, scenario, difficulty, biblical_wisdom, lesson, reflection, is_active, content_version)
values
('CASE-01', 'Strategic Trade-off', 'The Impossible Deadline',
 E'Kamu adalah Project Manager di sebuah perusahaan teknologi. Perusahaan sedang mengerjakan kontrak besar dengan tenggat tiga hari lagi. Fitur utama sudah selesai, tetapi sekitar 20% fitur pendukung masih memiliki bug minor.\n\nDua anggota tim mulai kelelahan. Klien telah mengumumkan tanggal peluncuran kepada publik, sementara CEO meminta rekomendasimu. Kamu harus mempertimbangkan kualitas, kapasitas tim, reputasi, dan komitmen perusahaan.',
 'entry',
 E'[{"reference":"Lukas 14:28","principle":"Menghitung biaya sebelum membangun."}]'::jsonb,
 'Tenggat, kapasitas tim, kualitas, dan komitmen kepada klien.',
 E'• Apakah komitmen kepada klien sudah mempertimbangkan kapasitas nyata tim?\n• Kapan kompromi ruang lingkup lebih bijaksana daripada memaksakan tenggat?\n• Bagaimana pemimpin menjaga kualitas tanpa mengabaikan keberlanjutan tim?',
 true, 1),
('CASE-02', 'Moral Ambiguity', 'The Unpaid Extra Mile',
 E'Kamu seorang freelancer yang sedang mengerjakan website untuk klien. Di tengah pengerjaan, klien meminta beberapa fitur tambahan yang tidak tercantum dalam kontrak.\n\nKlien mengatakan fitur tersebut sederhana dan berharap kamu bisa membantu tanpa biaya tambahan. Kamu sedang membutuhkan pemasukan dan berharap hubungan ini dapat menghasilkan proyek lanjutan. Namun, kamu juga memiliki pekerjaan lain dengan tenggat yang sudah disepakati.',
 'standard',
 E'[{"reference":"Kolose 3:23-24","principle":"Bekerja dengan segenap hati seperti untuk Tuhan."}]'::jsonb,
 'Batas profesional, kemurahan hati, kontrak, dan keberlanjutan pendapatan.',
 E'• Apakah menjaga batas kontrak selalu berarti kurang murah hati?\n• Bagaimana membedakan pelayanan sukarela dari eksploitasi tenaga?\n• Bagaimana menyampaikan batas profesional tanpa merendahkan klien?',
 true, 1),
('CASE-03', 'Strategic Trade-off', 'The Underperforming Employee',
 E'Beban kerja perusahaan meningkat. Salah satu anggota tim mengalami penurunan kinerja selama tiga bulan. Sebelumnya ia produktif, tetapi sekarang sering tidak mencapai target. Rekan-rekan lain mulai menanggung sebagian pekerjaannya.\n\nKaryawan tersebut masih memiliki pengetahuan teknis yang berharga, tetapi penyebab penurunan kinerjanya belum diketahui. Direktur meminta rekomendasimu dalam dua hari.',
 'entry',
 E'[{"reference":"Galatia 6:2","principle":"Saling menanggung beban."}]'::jsonb,
 'Kinerja, pemulihan, keadilan tim, dan pengembangan manusia.',
 E'• Bagaimana membantu seseorang bertumbuh tanpa memindahkan beban secara tidak adil kepada rekan kerjanya?\n• Kapan pendampingan perlu disertai target dan akuntabilitas?\n• Apakah perubahan kinerja sudah dibicarakan dengan orang yang bersangkutan sebelum keputusan dibuat?',
 true, 1),
('CASE-04', 'Moral Ambiguity', 'The Defective Supply',
 E'Perusahaan menerima 1.000 unit komponen elektronik dari pemasok tetap. Pemeriksaan awal menemukan sekitar 8% komponen memiliki cacat kecil. Komponen tersebut masih dapat berfungsi, tetapi tidak sepenuhnya memenuhi spesifikasi kontrak.\n\nPemasok menawarkan dua solusi: mengganti seluruh komponen bermasalah dalam dua minggu atau memberikan potongan harga 12% untuk seluruh pesanan.\n\nProduksi harus selesai dalam lima hari. Jika terlambat, perusahaan berisiko terkena penalti. Tim produksi berpendapat sebagian komponen cacat mungkin masih dapat digunakan.',
 'standard',
 E'[{"reference":"Filipi 2:4","principle":"Memperhatikan kepentingan orang lain."}]'::jsonb,
 'Kualitas, tanggung jawab pemasok, kompromi, dan tekanan tenggat.',
 E'• Apakah pembagian biaya antara perusahaan dan pemasok benar-benar adil?\n• Apakah komponen yang masih berfungsi otomatis layak digunakan?\n• Bagaimana tanggung jawab kontraktual dan keselamatan pengguna harus dipertimbangkan?',
 true, 1),
('CASE-05', 'Moral Ambiguity', 'The Investor''s Expectation',
 E'Perusahaanmu sedang bertumbuh. Seorang investor menawarkan tambahan modal besar untuk mempercepat ekspansi.\n\nInvestor meminta agar presentasi kepada calon investor berikutnya menampilkan proyeksi pertumbuhan yang lebih optimistis. Angka tersebut masih mungkin dicapai, tetapi membutuhkan asumsi yang agresif. Investor mengatakan praktik seperti ini lazim dilakukan untuk menarik pendanaan.\n\nJika pendanaan berhasil, perusahaan dapat membuka lapangan kerja baru dan memperluas dampak bisnis. Jika target tidak tercapai, kredibilitas perusahaan dapat dipertanyakan. Investor meminta jawaban sebelum akhir pekan.',
 'standard',
 E'[{"reference":"Amsal 11:1","principle":"Tuhan berkenan kepada neraca yang jujur."}]'::jsonb,
 'Transparansi, proyeksi, tekanan pertumbuhan, dan tanggung jawab kepada investor.',
 E'• Apa perbedaan optimisme, target, asumsi, dan fakta?\n• Apakah pengungkapan risiko cukup jika proyeksi dasarnya tetap tidak masuk akal?\n• Bagaimana menyajikan peluang pertumbuhan tanpa menyesatkan pihak yang mengambil keputusan?',
 true, 1),
('CASE-06', 'Strategic Trade-off', 'The Angry Customer',
 E'Sebuah produk perusahaan mengalami gangguan setelah pembaruan sistem. Sekitar 30 pelanggan terdampak, termasuk satu pelanggan korporat besar yang mengancam menghentikan kontrak.\n\nTim teknis memperkirakan perbaikan membutuhkan 48 jam. Pelanggan korporat meminta kompensasi dan pemulihan layanan dalam 12 jam.\n\nTim Customer Service menghadapi keluhan yang semakin banyak. Direktur meminta keputusan penanganan.',
 'entry',
 E'[{"reference":"Filipi 2:4","principle":"Memperhatikan kepentingan orang lain."}]'::jsonb,
 'Keadilan pelanggan, pemulihan layanan, kompensasi, dan prioritas.',
 E'• Apakah memperlakukan semua pelanggan sama selalu berarti adil?\n• Bagaimana membedakan prioritas berdasarkan urgensi dari perlakuan istimewa karena nilai kontrak?\n• Apakah kompensasi dapat menggantikan pemulihan layanan?',
 true, 1),
('CASE-07', 'Moral Ambiguity', 'The Confidential Information',
 E'Perusahaan teknologi tempatmu bekerja sedang mempersiapkan kerja sama dengan perusahaan besar.\n\nSeorang rekan kerja mengirimkan dokumen internal yang berisi informasi sensitif tentang calon mitra. Dari dokumen tersebut, kamu menemukan indikasi bahwa calon mitra pernah mengalami masalah keamanan data yang belum disampaikan secara resmi kepada perusahaanmu.\n\nKamu tidak tahu apakah informasi tersebut masih relevan atau sudah diselesaikan. Dokumen itu bukan bagian dari tugasmu dan aksesnya seharusnya terbatas.\n\nBesok pagi, tim manajemen akan mengambil keputusan final mengenai kerja sama.',
 'standard',
 E'[{"reference":"Efesus 5:11","principle":"Jangan turut mengambil bagian dalam perbuatan kegelapan, tetapi nyatakanlah apa yang salah."}]'::jsonb,
 'Kerahasiaan, pelaporan, kewenangan, dan keberanian menyampaikan risiko.',
 E'• Bagaimana menyampaikan kekhawatiran tanpa menyebarkan informasi sensitif?\n• Kapan kewajiban melapor lebih penting daripada kenyamanan hubungan kerja?\n• Bagaimana membedakan keberanian, kecurigaan, dan tindakan di luar kewenangan?',
 true, 1),
('CASE-08', 'Moral Ambiguity', 'The Preferred Partner',
 E'Perusahaan memilih mitra untuk proyek besar selama satu tahun.\n\nPartner A telah lama bekerja sama dengan perusahaan. Hubungan personal baik dan mereka memahami budaya kerja tim, tetapi harga penawarannya 15% lebih mahal.\n\nPartner B adalah perusahaan baru dengan reputasi profesional baik. Harganya lebih kompetitif dan teknologinya lebih modern, tetapi belum pernah bekerja sama dengan timmu.\n\nDirektur secara pribadi lebih menyukai Partner A. Tim Finance dan Operations merekomendasikan Partner B. Kamu diminta memberikan rekomendasi akhir.',
 'standard',
 E'[{"reference":"Amsal 16:11","principle":"Neraca dan timbangan yang betul adalah kepunyaan Tuhan."}]'::jsonb,
 'Loyalitas, objektivitas, hubungan bisnis, dan penggunaan sumber daya.',
 E'• Apakah loyalitas kepada mitra lama tetap tepat ketika perusahaan harus menjaga sumber daya?\n• Bagaimana memastikan evaluasi objektif tidak menjadi alasan untuk mengabaikan hubungan?\n• Bagaimana menyampaikan keputusan kepada pihak yang tidak terpilih dengan hormat?',
 true, 1),
('CASE-09', 'Strategic Trade-off', 'The Production Warning',
 E'Kamu memimpin operasional perusahaan manufaktur. Perusahaan sedang mengejar pesanan besar yang harus dikirim dalam tiga hari.\n\nSeorang operator senior melaporkan bahwa mesin utama mengeluarkan suara tidak normal dan menunjukkan getaran lebih tinggi dari biasanya.\n\nTim Maintenance memperkirakan ada dua kemungkinan: kerusakan ringan yang tidak memengaruhi hasil produksi, atau kerusakan komponen internal yang dapat menyebabkan mesin berhenti total jika terus digunakan.\n\nPemeriksaan menyeluruh membutuhkan 24 jam. Jika mesin dihentikan sekarang, perusahaan mungkin terlambat memenuhi pesanan. Jika tetap beroperasi dan mesin benar-benar rusak, kerugian bisa jauh lebih besar.',
 'entry',
 E'[{"reference":"Amsal 22:3","principle":"Orang bijak melihat bahaya dan menghindarinya."}]'::jsonb,
 'Keselamatan, risiko operasional, tenggat, dan keberlanjutan produksi.',
 E'• Apakah target produksi sepadan dengan risiko keselamatan?\n• Apakah sistem pemeliharaan preventif perusahaan sudah memadai?\n• Bagaimana pemimpin membangun budaya agar operator berani melaporkan bahaya?\n\nCatatan keselamatan: jika ada indikasi bahaya nyata terhadap pekerja, prosedur keselamatan dan kewajiban hukum harus diutamakan.',
 true, 1),
('CASE-10', 'Strategic Trade-off', 'The Promotion Decision',
 E'Salah satu posisi manajerial kosong karena manajer sebelumnya mengundurkan diri.\n\nKandidat A telah bekerja selama tujuh tahun. Ia loyal, memahami budaya perusahaan, dan dihormati tim. Namun, kemampuan strategis dan pengambilan keputusannya belum terlalu kuat.\n\nKandidat B baru bekerja selama dua tahun. Ia analitis, inovatif, dan memiliki hasil kerja sangat baik. Namun, pengalaman memimpin tim masih terbatas dan beberapa rekan menganggapnya terlalu ambisius.\n\nDirektur meminta rekomendasimu. Keputusan ini akan memengaruhi produktivitas, motivasi karyawan, dan arah perusahaan.',
 'entry',
 E'[{"reference":"1 Timotius 4:12","principle":"Jangan seorang pun menganggap engkau rendah karena engkau muda."}]'::jsonb,
 'Merit, loyalitas, pengembangan pemimpin, dan keadilan organisasi.',
 E'• Apakah senioritas selalu sejalan dengan kesiapan memimpin?\n• Bagaimana mengakui loyalitas tanpa mengabaikan kompetensi?\n• Bagaimana organisasi mendukung pemimpin baru dan menjaga martabat kandidat yang tidak terpilih?',
 true, 1)
on conflict (id) do update set
  category = excluded.category,
  title = excluded.title,
  scenario = excluded.scenario,
  difficulty = excluded.difficulty,
  biblical_wisdom = excluded.biblical_wisdom,
  lesson = excluded.lesson,
  reflection = excluded.reflection,
  is_active = true,
  content_version = excluded.content_version,
  updated_at = now();

-- ---------------------------------------------------------------------------
-- 4) matriks konsekuensi 10 kasus (capital FLAT via capital_delta)
-- ---------------------------------------------------------------------------
insert into public.case_decisions (case_id, option_code, decision_text, capital_percent, capital_delta, trust_delta, integrity_delta, wisdom_delta, impact_delta)
values
('CASE-01','A','Extra Mile Bonus. Tawarkan bonus tambahan kepada tim agar bersedia bekerja lembur. Target peluncuran tetap dipertahankan, dengan risiko kelelahan dan meningkatnya kemungkinan kesalahan.',0, 4, 2,-5,-3, 2),
('CASE-01','B','Phased Launch. Negosiasikan peluncuran sesuai jadwal dengan fitur yang sudah stabil. Fitur pendukung yang tersisa akan dirilis pada pembaruan berikutnya.',0,-7,-3, 3, 6, 3),
('CASE-01','C','Resource Reassignment. Pindahkan sebagian pekerjaan kepada anggota departemen lain. Ini dapat mempercepat penyelesaian, tetapi membutuhkan waktu koordinasi dan berisiko mengganggu pekerjaan departemen tersebut.',0, 3,-6, 1, 4,-3),
('CASE-01','D','Quality Gate. Pertahankan proses pengujian. Jika standar kualitas belum terpenuhi, rekomendasikan penundaan meskipun perusahaan berisiko kehilangan peluang kontrak lanjutan.',0,-4, 5, 4, 2, 3),
('CASE-02','A','Relationship Investment. Kerjakan sebagian besar permintaan tambahan tanpa biaya sebagai investasi hubungan jangka panjang. Kamu berharap kepercayaan klien akan menghasilkan pekerjaan berikutnya.',0,-10, 7, 3,-5, 5),
('CASE-02','B','Scope and Approval. Buat estimasi biaya tambahan dan minta persetujuan sebelum mengerjakan fitur di luar kontrak. Kamu tetap dapat memberikan beberapa revisi kecil sebagai bentuk pelayanan.',0, 6,-5, 4, 5, 2),
('CASE-02','C','Contract First. Selesaikan seluruh ruang lingkup kontrak terlebih dahulu. Setelah proyek selesai, kamu dapat mempertimbangkan permintaan tambahan sebagai pekerjaan baru.',0, 4,-7, 5, 3,-4),
('CASE-02','D','Shared Delivery. Ajak freelancer lain membantu fitur tambahan dan sepakati pembagian pendapatan dengan klien. Ini menjaga tenggat, tetapi menambah koordinasi dan mengurangi margin.',0,-5, 3, 2, 5, 7),
('CASE-03','A','Performance Recovery. Tetapkan target pemulihan yang jelas dan lakukan evaluasi setelah 30 hari. Karyawan tetap memegang tanggung jawab utamanya selama masa evaluasi.',0, 3,-4, 3, 7, 3),
('CASE-03','B','Temporary Adjustment. Kurangi sementara sebagian tanggung jawabnya dan distribusikan pekerjaan kepada anggota tim lain. Evaluasi kembali setelah satu bulan.',0,-5, 5, 3, 3, 2),
('CASE-03','C','Mentorship Approach. Tunjuk mentor senior dan sediakan waktu khusus untuk pendampingan. Target tetap dipertahankan, tetapi kapasitas tim untuk sementara berkurang.',0,-4, 3, 4, 6, 6),
('CASE-03','D','Role Realignment. Rekomendasikan pemindahan karyawan ke peran yang lebih sesuai dengan kemampuan yang saat ini terlihat. Posisi lamanya segera diisi agar operasional tidak terganggu.',0, 5,-6, 1, 3,-4),
('CASE-04','A','Selective Acceptance. Terima seluruh komponen, pisahkan 8% yang bermasalah, gunakan hanya komponen yang lolos pemeriksaan tambahan, dan minta pemasok mengganti sisanya.',0,-9, 2, 7, 4, 5),
('CASE-04','B','Price Adjustment. Terima seluruh komponen dengan potongan harga 12%. Minta tim teknis melakukan pemeriksaan tambahan dan menentukan komponen yang masih layak digunakan.',0, 7,-6,-5, 4,-4),
('CASE-04','C','Full Replacement. Tolak seluruh batch dan minta pemasok mengganti komponen sesuai kontrak. Terima risiko keterlambatan demi menjaga standar kualitas.',0,-4, 5, 6, 7, 4),
('CASE-04','D','Shared Responsibility. Negosiasikan penggantian sebagian komponen dengan pemasok. Perusahaan menanggung biaya pemeriksaan dan pengerjaan ulang agar produksi tetap berjalan.',0,-6, 4, 3, 5, 4),
('CASE-05','A','Aggressive Projection. Gunakan proyeksi optimistis sesuai permintaan investor. Kamu percaya tim mampu mengejar target, meskipun risikonya tinggi.',0, 8,-7,-11,-4, 2),
('CASE-05','B','Conservative Disclosure. Tolak proyeksi agresif dan tampilkan hanya angka yang didukung data historis. Terima kemungkinan investor membatalkan pendanaan.',0,-9, 4, 8, 6, 2),
('CASE-05','C','Conditional Agreement. Setujui proyeksi optimistis, tetapi jelaskan asumsi, risiko, dan skenario alternatif secara terbuka dalam laporan.',0, 6, 1, 4, 5, 3),
('CASE-05','D','Independent Validation. Minta pihak independen meninjau proyeksi bisnis sebelum laporan diserahkan. Proses ini membutuhkan biaya dan waktu serta dapat membuat investor kehilangan kesabaran.',0,-6, 6, 7, 5, 4),
('CASE-06','A','Priority Recovery. Alihkan sebagian besar tim teknis untuk menangani pelanggan korporat terlebih dahulu. Berikan kompensasi sesuai nilai kontrak jika layanan tidak pulih dalam 12 jam.',0,-9, 7, 4,-3, 5),
('CASE-06','B','Equal Treatment. Tangani pelanggan berdasarkan urutan laporan masuk. Sampaikan estimasi 48 jam secara transparan dan berikan pembaruan berkala.',0,-3,-4, 4, 7, 3),
('CASE-06','C','Service Compensation. Tawarkan kompensasi yang sama kepada seluruh pelanggan terdampak, sambil tetap menjalankan jadwal perbaikan teknis.',0,-8, 6, 3, 2, 4),
('CASE-06','D','Emergency Team. Bentuk tim khusus untuk mempercepat perbaikan bagi semua pelanggan. Ambil tenaga dari proyek lain sehingga beberapa pekerjaan internal tertunda.',0,-6, 6, 4, 5, 7),
('CASE-07','A','Formal Escalation. Laporkan temuan kepada atasan dan tim Compliance melalui jalur resmi. Jangan menyebarkan dokumen atau mengambil kesimpulan sebelum verifikasi.',0,-2, 3, 6, 5, 3),
('CASE-07','B','Direct Verification. Hubungi rekan kerja yang mengirimkan dokumen untuk meminta penjelasan. Pastikan informasi valid sebelum memutuskan apakah perlu dilaporkan.',0,-8, 6, 4, 2, 8),
('CASE-07','C','Confidential Warning. Sampaikan kekhawatiran secara pribadi kepada salah satu pengambil keputusan agar mereka mempertimbangkan risiko, tanpa mengedarkan dokumen.',0, 2,-5, 3, 6, 2),
('CASE-07','D','Independent Investigation. Lakukan pemeriksaan mandiri melalui sumber informasi yang tersedia sebelum menyampaikan temuan kepada manajemen. Ini dapat membantu memastikan fakta, tetapi berpotensi melampaui kewenangan.',0,-4, 1, 8, 7, 4),
('CASE-08','A','Loyalty First. Pilih Partner A. Hubungan jangka panjang dan kepercayaan yang sudah dibangun memiliki nilai yang tidak selalu dapat diukur dengan harga.',0,-4, 6, 9, 5, 2),
('CASE-08','B','Competitive Evaluation. Nilai kedua kandidat berdasarkan kriteria objektif: harga, kualitas, teknologi, kapasitas, dan risiko. Pilih mitra dengan hasil evaluasi terbaik.',0, 5,-2, 4, 5, 2),
('CASE-08','C','Strategic Partnership. Pilih Partner A, tetapi negosiasikan ulang harga dan target kinerja. Hubungan jangka panjang dapat menjadi keuntungan strategis jika kesepakatan lebih kompetitif.',0,-8, 4, 7, 6, 4),
('CASE-08','D','Dual Partnership. Bagi proyek menjadi dua bagian dan libatkan kedua mitra. Ini mengurangi ketergantungan pada satu pihak, tetapi koordinasi dan pengawasan lebih kompleks.',0, 7,-8,-7, 2, 2),
('CASE-09','A','Continue with Monitoring. Lanjutkan produksi dengan pengawasan ketat. Operator mencatat perubahan kondisi mesin setiap jam dan tim Maintenance disiapkan untuk tindakan darurat.',0,-10,-2, 8, 7, 7),
('CASE-09','B','Reduced Operation. Turunkan kapasitas produksi dan batasi beban mesin. Produksi melambat, tetapi tekanan operasional berkurang sambil menunggu pemeriksaan.',0,-5, 3, 4, 7, 4),
('CASE-09','C','Full Stop and Inspection. Hentikan mesin dan lakukan pemeriksaan menyeluruh. Terima risiko keterlambatan daripada mengambil risiko kerusakan besar atau kecelakaan kerja.',0,-10,-2, 5, 6, 7),
('CASE-09','D','Alternative Production. Alihkan sebagian produksi ke mesin lain atau fasilitas mitra. Biaya meningkat dan koordinasi lebih kompleks, tetapi ketergantungan pada mesin bermasalah berkurang.',0,-7, 2, 5, 5, 3),
('CASE-10','A','Reward Loyalty. Promosikan Kandidat A. Pengabdian dan loyalitas selama tujuh tahun layak mendapat pengakuan. Berikan pelatihan tambahan untuk mengembangkan kemampuan strategisnya.',0, 5,-4, 3, 2, 2),
('CASE-10','B','Merit-Based Promotion. Promosikan Kandidat B berdasarkan kompetensi dan pencapaian. Berikan pendampingan kepemimpinan agar ia mampu mengelola tim dengan baik.',0, 3,-5, 3, 4, 3),
('CASE-10','C','Interim Leadership. Tunjuk Kandidat A sebagai manajer sementara selama tiga bulan, sementara Kandidat B diberi tanggung jawab proyek strategis. Evaluasi kembali berdasarkan hasil nyata.',0,-5, 2, 4, 7, 6),
('CASE-10','D','External Recruitment. Buka kesempatan bagi kandidat eksternal. Kedua kandidat internal tetap diberi kesempatan berkembang, tetapi perusahaan membutuhkan perspektif dan pengalaman baru.',0,-9,-4, 2, 4, 3)
on conflict (case_id, option_code) do update set
  decision_text = excluded.decision_text,
  capital_percent = excluded.capital_percent,
  capital_delta = excluded.capital_delta,
  trust_delta = excluded.trust_delta,
  integrity_delta = excluded.integrity_delta,
  wisdom_delta = excluded.wisdom_delta,
  impact_delta = excluded.impact_delta;

-- ---------------------------------------------------------------------------
-- 5) soft-retire 20 kasus lama (tidak dihapus - masih dirujuk FK sesi riwayat)
-- ---------------------------------------------------------------------------
update public.cases set is_active = false where id like 'WF-%';
