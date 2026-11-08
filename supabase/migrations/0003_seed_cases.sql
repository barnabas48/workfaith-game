-- ============================================================================
-- WORK & FAITH — Migration 0003: Seed 20 kasus (sumber: Case Library v1.0)
-- 20 kasus × 4 keputusan (A-D) + consequence matrix terpisah + Biblical Wisdom.
-- Idempoten: re-run aman (on conflict do update).
-- Baseline balancing v1.0 — jangan mengubah angka tanpa versi dokumen ahli
-- terdokumentasi (instruksi §15 dan catatan Case Library).
-- ============================================================================

insert into public.cases (id, category, title, scenario, difficulty, biblical_wisdom, lesson, reflection)
values
  ('WF-001', 'Business Foundation', 'The Cheap Supplier',
   'Kamu menemukan pemasok baru yang menawarkan harga bahan baku 30% lebih murah. Ada indikasi pemasok menggunakan tenaga kerja dengan upah tidak layak, meskipun kualitas barang memenuhi standar.',
   'standard',
   '[
     { "reference": "Amsal 16:8", "principle": "Lebih baik memperoleh sedikit dengan kebenaran daripada banyak dengan ketidakadilan.", "context": "Amsal membandingkan dua jenis laba: yang besar tetapi lahir dari ketidakadilan dihitung lebih rendah daripada yang kecil tetapi bersih. Dalam dilema ini, margin dari sistem yang menindas pekerja pemasok bukan ukuran keberhasilan." },
     { "reference": "Yakobus 5:4", "principle": "Tuhan memperhatikan upah pekerja yang ditahan secara tidak adil.", "context": "Yakobus mengecam pemilik lahan yang menahan upah pekerja pemetong. Prinsipnya melebar: rantai pengadaan kita juga bagian dari tanggung jawab kita terhadap upah yang layak." }
   ]'::jsonb,
   'Keuntungan tidak selalu menjadi ukuran keberhasilan bisnis.',
   'Apakah keuntungan yang besar masih layak dikejar jika ada orang lain yang harus menanggung kerugiannya?'),

  ('WF-002', 'Business Foundation', 'The Hidden Cost',
   'Bisnis berkembang. Untuk menghemat biaya operasional, kamu mempertimbangkan mengurangi prosedur pemeriksaan kualitas. Produk kemungkinan tetap bisa dijual, tetapi risiko kerusakan kecil meningkat.',
   'standard',
   '[
     { "reference": "Lukas 14:28", "principle": "Menghitung biaya sebelum membangun.", "context": "Yesus mencontohkan menara yang dibangun setelah biayanya dihitung. Penghematan yang menyembunyikan risiko kualitas bukan perhitungan yang jujur terhadap masa depan bisnis." },
     { "reference": "Amsal 22:3", "principle": "Orang bijak melihat bahaya dan mengambil tindakan pencegahan.", "context": "Amsal menyandingkan orang bijak dan orang bodoh: bijak bertindak sebelum bahaya datang. Sistem pemeriksaan kualitas adalah tindakan pencegahan, bukan biaya mubazir." }
   ]'::jsonb,
   'Efisiensi tanpa pertimbangan risiko dapat menjadi kerugian jangka panjang.',
   'Apakah penghematan hari ini benar-benar menguntungkan jika menciptakan masalah di masa depan?'),

  ('WF-003', 'Business Foundation', 'The Investor''s Condition',
   'Seorang investor menawarkan modal besar untuk mempercepat pertumbuhan perusahaan. Ia meminta hak menentukan arah bisnis dan mengharuskan perusahaan menghentikan program sosial.',
   'standard',
   '[
     { "reference": "Amsal 15:22", "principle": "Rencana berhasil melalui banyak penasihat.", "context": "Amsal menekankan pentingnya menimbang banyak nasihat sebelum memutuskan, termasuk ketika tawaran modal datang dengan syarat yang mengubah arah perusahaan." },
     { "reference": "Matius 16:26", "principle": "Tidak ada gunanya memperoleh seluruh dunia jika kehilangan jiwa.", "context": "Yesus menakar keuntungan besar melawan nilai yang tak ternilai. Pertumbuhan yang mengorbankan visi dan tujuan dasar perusahaan patut ditanya ulang." }
   ]'::jsonb,
   'Pertumbuhan bisnis perlu sejalan dengan nilai dan tujuan yang mendasarinya.',
   'Batas apa yang tidak boleh kamu kompromikan sekalipun ada peluang keuntungan besar?'),

  ('WF-004', 'Business Foundation', 'The Price War',
   'Kompetitor menurunkan harga secara drastis dan pelanggan mulai berpindah. Kamu harus menentukan strategi agar perusahaan tetap kompetitif.',
   'standard',
   '[
     { "reference": "Amsal 14:23", "principle": "Setiap jerih payah membawa keuntungan.", "context": "Amsal menghargai kerja nyata dibanding omong kosong. Strategi harga yang berkelanjutan harus dibangun dari nilai kerja dan kualitas, bukan sekadar balas dendam harga." },
     { "reference": "Filipi 2:4", "principle": "Memperhatikan kepentingan orang lain, bukan hanya kepentingan sendiri.", "context": "Paulus mengajak menaruh perhatian juga pada pihak lain. Di tengah perang harga, pelanggan dan mitra bukan target kemenangan, tetapi pihak yang dilayani." }
   ]'::jsonb,
   'Kompetisi bukan hanya tentang menjadi yang termurah.',
   'Apakah kamu sedang membangun bisnis yang bernilai atau hanya berusaha mengalahkan pesaing?'),

  ('WF-005', 'Leadership & People', 'The Unfair Employee',
   'Karyawan berkinerja tinggi sering merendahkan rekan kerja dan menciptakan konflik. Kontribusinya terhadap keuntungan perusahaan sangat besar.',
   'standard',
   '[
     { "reference": "Efesus 4:29", "principle": "Perkataan seharusnya membangun orang yang mendengarnya.", "context": "Paulus menetapkan standar perkataan yang membangun, bukan merendahkan. Kinerja tinggi tidak menebus lisan yang merusak suasana tim." },
     { "reference": "Kolose 3:12-13", "principle": "Mengenakan belas kasihan, kemurahan, kerendahan hati, kelemahlembutan, dan kesabaran.", "context": "Paulus menjelaskan cara komunitas menghadapi konflik: dengan karakter yang lembut namun jujur. Pembinaan dan mediasi sejalan dengan prinsip ini, bukan mengabaikan masalah." }
   ]'::jsonb,
   'Kinerja tinggi tidak otomatis berarti seseorang menjadi aset yang sehat bagi organisasi.',
   'Bagaimana kamu menjaga standar kinerja tanpa mengorbankan martabat manusia?'),

  ('WF-006', 'Leadership & People', 'The Employee in Need',
   'Seorang karyawan meminta bantuan finansial karena keluarganya mengalami keadaan darurat. Perusahaan sedang menghadapi arus kas yang cukup ketat.',
   'standard',
   '[
     { "reference": "Galatia 6:2", "principle": "Bertolong-tolonganlah menanggung beban.", "context": "Paulus menggambarkan komunitas yang saling menanggung beban. Terganggulasi karyawan dalam darurat juga bagian dari tanggung jawab organisasi, diimbangi kehati-hatian finansial." },
     { "reference": "Amsal 3:27", "principle": "Jangan menahan kebaikan dari orang yang berhak menerimanya.", "context": "Amsal menegur yang sanggup menolong namun menunda. Dilemmanya: berapa jauh kemampuan perusahaan yang sedang ketat, dan bagaimana menolong dengan cara yang bertanggung jawab." }
   ]'::jsonb,
   'Kepedulian perlu diwujudkan dengan tindakan yang bijaksana dan bertanggung jawab.',
   'Bagaimana kamu dapat menolong orang lain tanpa mengabaikan tanggung jawab terhadap organisasi?'),

  ('WF-007', 'Leadership & People', 'The Office Conflict',
   'Dua kepala divisi saling menyalahkan atas kegagalan proyek besar. Konflik tersebut mulai memengaruhi seluruh tim.',
   'standard',
   '[
     { "reference": "Matius 18:15", "principle": "Menyelesaikan persoalan secara langsung dengan pihak yang bersangkutan.", "context": "Yesus menyediakan jalan penyelesaian konflik yang dimulai dari pihak-pihak terkait, dengan fakta dan langsung. Memihak atau menghukum massal sebelum itu terjadi tidak selaras." },
     { "reference": "Yakobus 1:19", "principle": "Cepat mendengar, lambat berkata-kata, dan lambat marah.", "context": "Yakobus menekankan sikap yang menahan reaksi emosional. Pemimpin didorong memisahkan fakta dari emosi sebelum menetapkan tanggung jawab pada kedua divisi." }
   ]'::jsonb,
   'Pemimpin perlu membedakan fakta, emosi, dan tanggung jawab.',
   'Apakah kamu menyelesaikan konflik atau hanya menghentikan pertengkarannya?'),

  ('WF-008', 'Leadership & People', 'The Promotion Dilemma',
   'Dua kandidat untuk posisi manajer: kandidat pertama sangat kompeten dan menghasilkan keuntungan, tetapi kurang mampu membangun tim. Kandidat kedua memiliki kepemimpinan baik, tetapi pengalaman terbatas.',
   'standard',
   '[
     { "reference": "1 Timotius 3:1-7", "principle": "Karakter dan kematangan merupakan bagian penting dari kepemimpinan.", "context": "Paulus merinci syarat karakter pemimpin jemaat. Prinsipnya berlaku luas: jabatan tanggung jawab diukur dari kematangan, bukan hanya pencapaian angka." },
     { "reference": "Amsal 11:14", "principle": "Keselamatan terdapat dalam banyak penasihat.", "context": "Amsal menanamkan kehati-hatian melalui banyak penasihat. Menunda keputusan promosi dan menguji keduanya lewat proyek adalah bentuk menimbang dengan tenang." }
   ]'::jsonb,
   'Kompetensi dan karakter perlu dipertimbangkan bersama.',
   'Apakah orang terbaik untuk menghasilkan sesuatu selalu menjadi orang terbaik untuk memimpin orang lain?'),

  ('WF-009', 'Market & Customer', 'The Viral Opportunity',
   'Produk sedang viral. Permintaan meningkat drastis. Agensi menawarkan promosi besar dengan klaim pemasaran berlebihan, tetapi berpotensi meningkatkan penjualan.',
   'standard',
   '[
     { "reference": "Amsal 12:22", "principle": "Bibir dusta adalah kekejian bagi Tuhan, sedangkan orang yang berlaku setia dikenan-Nya.", "context": "Amsal menetapkan nilai kejujuran identitas bisnis. Klaim pemasaran yang melebihi bukti adalah bentuk dusta, sekalipun nomor penjualannya melonjak." },
     { "reference": "Efesus 4:25", "principle": "Berkata benar seorang kepada yang lain.", "context": "Paulus mengaitkan keunggulan jemaat dengan kejujuran. Komunikasi pemasaran yang setia pada fakta adalah dasar kepercayaan pelanggan jangka panjang." }
   ]'::jsonb,
   'Popularitas dan pertumbuhan tidak boleh dibangun di atas informasi yang menyesatkan.',
   'Apakah kamu bersedia kehilangan peluang viral demi mempertahankan kepercayaan pelanggan?'),

  ('WF-010', 'Market & Customer', 'The Angry Customer',
   'Pelanggan mempublikasikan keluhan di media sosial. Keluhannya sebagian benar, tetapi ia juga menyampaikan informasi yang tidak akurat. Unggahannya mulai viral.',
   'standard',
   '[
     { "reference": "Amsal 15:1", "principle": "Jawaban yang lemah lembut meredakan kegeraman.", "context": "Amsal melihat bentuk respons menentukan arah konflik. Pembelaan tajam memperbesar api; jawaban yang tenang membuka ruang pemeriksaan fakta bersama." },
     { "reference": "Matius 5:23-24", "principle": "Pentingnya berdamai ketika ada persoalan dengan sesama.", "context": "Yesus menaruh pendamaian di atas ritual ibadah. Menyelesaikan persoalan dengan pelanggan lebih penting daripada menang perdebatan publik." }
   ]'::jsonb,
   'Respons yang bijaksana membutuhkan pengendalian diri dan keadilan.',
   'Apakah tujuanmu menyelesaikan masalah atau memenangkan perdebatan?'),

  ('WF-011', 'Market & Customer', 'The Defective Batch',
   'Sebagian produk yang sudah dikirim ternyata memiliki cacat produksi. Jumlahnya belum diketahui. Penarikan seluruh produk membutuhkan biaya besar.',
   'hard',
   '[
     { "reference": "Amsal 28:13", "principle": "Orang yang mengakui dan meninggalkan kesalahan akan mendapat belas kasihan.", "context": "Amsal menempatkan pengakuan kesalahan langsung di depan jalur belas kasihan. Menyembunyikan kesalahan menanggung risiko yang lebih besar, sekalipun biayanya mahal." },
     { "reference": "Lukas 16:10", "principle": "Setia dalam perkara kecil menunjukkan kesetiaan dalam perkara besar.", "context": "Yesus menormalkan kesetiaan pada hal-hal kecil; tanggung jawab produk datang sebelum kegagalan diketahui publik." }
   ]'::jsonb,
   'Tanggung jawab tidak hanya berlaku ketika kesalahan sudah diketahui publik.',
   'Apa yang akan kamu lakukan jika mengakui kesalahan justru dapat mengancam keberlangsungan bisnismu?'),

  ('WF-012', 'Market & Customer', 'The Customer Data',
   'Perusahaan teknologi menawarkan uang untuk membeli data pelanggan. Data dapat digunakan untuk pemasaran. Pelanggan belum memberikan persetujuan untuk membagikan data mereka.',
   'standard',
   '[
     { "reference": "Amsal 11:1", "principle": "Neraca serong adalah kekejian bagi Tuhan, tetapi batu timbangan yang tepat dikenan-Nya.", "context": "Amsal menuntut kejujuran ukuran dalam segala perdagangan. Menjual sesuatu yang bukan sepenuhnya milik kita tanpa persetujuan adalah pengukuran yang tidak adil terhadap hak pelanggan." },
     { "reference": "Matius 7:12", "principle": "Perlakukan orang lain sebagaimana kamu ingin diperlakukan.", "context": "Yesus menetapkan prinsip etika yang dasar: perlakukan data pelanggan sebagaimana kamu inginkan datamu sendiri diperlakukan." }
   ]'::jsonb,
   'Kepercayaan pelanggan merupakan tanggung jawab, bukan sekadar aset komersial.',
   'Apakah sesuatu yang bisa dijual otomatis berarti sesuatu yang pantas dijual?'),

  ('WF-013', 'Growth & Crisis', 'The Expansion Contract',
   'Kontrak besar dapat meningkatkan omzet secara signifikan. Perusahaan harus menambah kapasitas dengan cepat dan mengandalkan beberapa karyawan untuk bekerja lembur.',
   'standard',
   '[
     { "reference": "Amsal 21:5", "principle": "Rancangan orang rajin mendatangkan kelimpahan.", "context": "Amsal menautkan kelimpahan pada rencana yang cermat. Menerima pertumbuhan dengan jadwal bertahap atau mitra yang memenuhi standar lebih selamat daripada lembur paksa yang tak terukur." },
     { "reference": "Lukas 14:28", "principle": "Menghitung biaya sebelum memulai pembangunan.", "context": "Yesus mengajak menghitung kapasitas sebelum komitmen besar. Pertanyaan reflektif: apakah perusahaan sudah siap menanggung pertumbuhan yang sedang ditawarkan?" }
   ]'::jsonb,
   'Tidak semua peluang pertumbuhan harus diambil dengan cara yang sama.',
   'Apakah perusahaanmu siap menerima pertumbuhan yang sedang ditawarkan?'),

  ('WF-014', 'Growth & Crisis', 'The Cash Flow Crisis',
   'Perusahaan mengalami krisis arus kas. Beberapa pelanggan belum membayar tagihan, sementara gaji karyawan dan biaya operasional harus segera dibayarkan.',
   'hard',
   '[
     { "reference": "Amsal 22:7", "principle": "Peminjam menjadi budak bagi yang mengutangi.", "context": "Amsal ingatkan beban utang: pinjaman berbunga tinggi yang mengendalikan gerak perusahaan patut ditimbang berbahayanya, terutama saat hanya menunda masalah." },
     { "reference": "Roma 13:7", "principle": "Berikan kepada setiap orang apa yang wajib diberikan kepadanya.", "context": "Paulus menekankan kewajiban yang dilunaskan pada pihaknya masing-masing. Gaji karyawan dan tagihan adalah kewajiban yang wajib dibayar; menahannya hanya bisa dibenarkan lewat kesepakatan yang terbuka." }
   ]'::jsonb,
   'Krisis keuangan menuntut prioritas, transparansi, dan tanggung jawab.',
   'Bagaimana kamu membedakan keputusan darurat yang bijaksana dengan keputusan yang hanya menunda masalah?'),

  ('WF-015', 'Growth & Crisis', 'The Broken Machine',
   'Mesin produksi utama rusak. Memperbaikinya membutuhkan biaya besar. Mesin alternatif lebih murah, tetapi berisiko menghasilkan produk dengan kualitas sedikit lebih rendah.',
   'standard',
   '[
     { "reference": "Amsal 24:27", "principle": "Persiapkan pekerjaan di luar dan selesaikan dahulu sebelum membangun rumah.", "context": "Amsal memandang urutan pekerjaan dengan persiapan yang terencana; ketahanan kualitas produksi diukur dari bagaimana persiapannya diatur." },
     { "reference": "Pengkhotbah 3:1", "principle": "Untuk segala sesuatu ada masanya.", "context": "Pengkhotbah menegaskan ketepatan waktu setiap tindakan; mengurangi produksi sementara sambil mencari solusi adalah langkah yang punya masanya sendiri." }
   ]'::jsonb,
   'Keputusan operasional yang baik membutuhkan perencanaan dan kemampuan mengelola keterbatasan.',
   'Apakah keputusan tercepat selalu menjadi keputusan paling efisien?'),

  ('WF-016', 'Growth & Crisis', 'The Acquisition Offer',
   'Perusahaan besar menawarkan membeli bisnismu dengan harga menarik. Jika menerima, kamu memperoleh keuntungan finansial besar, tetapi sebagian besar karyawan kemungkinan kehilangan pekerjaan akibat restrukturisasi.',
   'hard',
   '[
     { "reference": "Markus 8:36", "principle": "Apa gunanya memperoleh seluruh dunia tetapi kehilangan nyawa?", "context": "Yesus menakar keuntungan dengan harga yang dibayar dari pihak lain; kesepakatan yang menggilir nasib ribuan karyawan membutuhkan pertimbangan yang lebih dalam." },
     { "reference": "Filipi 2:4", "principle": "Memperhatikan kepentingan orang lain, bukan hanya kepentingan sendiri.", "context": "Paulus mengajak menaruh kepentingan pihak lain terlebih dahulu; nasib karyawan menjadi titik utama pertimbangan sebelum tawaran diterima." }
   ]'::jsonb,
   'Kesuksesan finansial membawa tanggung jawab terhadap orang-orang yang terdampak.',
   'Ketika perusahaan menjadi milik orang lain, tanggung jawab apa yang masih harus kamu perjuangkan?'),

  ('WF-017', 'Faith in Action', 'The Generous Business',
   'Bisnis mendapatkan keuntungan stabil. Tim mengusulkan program bantuan masyarakat, tetapi perusahaan juga membutuhkan dana untuk memperkuat operasional dan mempersiapkan ekspansi.',
   'standard',
   '[
     { "reference": "2 Korintus 9:7", "principle": "Memberi dengan sukacita, bukan dengan sedih hati atau karena paksaan.", "context": "Paulus menautkan kedermawanan pada hati yang tulus; program bantuan yang berkelanjutan harus lahir dari evaluasi yang sehat atas tujuan nyata perusahaan." },
     { "reference": "Amsal 19:17", "principle": "Siapa menaruh belas kasihan kepada orang lemah memuliakan Tuhan.", "context": "Amsal memandang belas kasihan sebagai bentuk perhormatan kepada Allah, yang memberikan dasar bagi perusahaan yang memanfaatkan keuntungan stabilnya." }
   ]'::jsonb,
   'Kedermawanan perlu disertai ketulusan, perencanaan, dan keberlanjutan.',
   'Apakah memberi hanya dilakukan ketika bisnis memiliki kelebihan, atau merupakan bagian dari nilai yang membentuk bisnis itu sendiri?'),

  ('WF-018', 'Faith in Action', 'The Unethical Partnership',
   'Perusahaan menawarkan kerja sama yang sangat menguntungkan. Namun, kamu mengetahui bahwa perusahaan tersebut memiliki praktik bisnis yang merugikan masyarakat. Kontrak ini dapat membantu bisnis keluar dari tekanan finansial.',
   'hard',
   '[
     { "reference": "Amsal 10:9", "principle": "Siapa bersih kelakuannya, aman jalannya.", "context": "Amsal menautkan kebersihan jalur hidup dengan keamanan; perusahaan yang bersih tidak menempatkan untung di atas praktik yang merugikan orang lain." },
     { "reference": "1 Korintus 15:33", "principle": "Pergaulan yang buruk merusakkan kebiasaan yang baik.", "context": "Paulus memperingatkan pengaruh asosiasi terhadap karakter. Relasi bisnis dengan praktik yang merugikan masyarakat lambat laun mengubah arah perusahaan." }
   ]'::jsonb,
   'Relasi bisnis dapat memengaruhi karakter dan arah perusahaan.',
   'Seberapa jauh kamu bersedia bekerja sama dengan pihak lain demi menyelamatkan bisnismu?'),

  ('WF-019', 'Faith in Action', 'The Cost of Success',
   'Bisnis berkembang pesat. Kamu mendapat banyak undangan, kesempatan, dan tanggung jawab baru. Namun, waktu bersama keluarga, kesehatan, dan kehidupan rohani mulai terabaikan.',
   'hard',
   '[
     { "reference": "Markus 8:36", "principle": "Tidak ada gunanya memperoleh seluruh dunia jika kehilangan nyawa.", "context": "Yesus menakarkan keuntungan melawan hal esensial; momentum pertumbuhan tidak boleh diutamakan ketika keluarga, kesehatan, dan hidup rohani menjadi korban." },
     { "reference": "Matius 6:33", "principle": "Carilah dahulu Kerajaan Allah dan kebenarannya.", "context": "Yesus menetapkan urutan prioritas yang sehat: hal yang menjadi dasar diletakkan lebih dulu daripada perluasan kesuksesan ekonomi." },
     { "reference": "Mazmur 127:2", "principle": "Tuhan memberikan kepada yang dicintai-Nya saat tidur.", "context": "Mazmur mengingatkan bahwa keberhasilan tidak selalu lahir dari kerja tanpa henti; istirahat dan batas yang sehat bagian dari kebijaksanaan." }
   ]'::jsonb,
   'Kesuksesan tidak seharusnya membuat seseorang kehilangan hal-hal yang paling penting.',
   'Apa yang mungkin sedang kamu korbankan tanpa menyadarinya demi mengejar kesuksesan?'),

  ('WF-020', 'Faith in Action', 'The Final Sacrifice',
   'Perusahaan menghadapi keputusan besar. Sebuah proyek dapat menyelamatkan ribuan pekerjaan dan memberikan keuntungan besar, tetapi membutuhkan pengorbanan pribadi yang sangat besar dari kamu sebagai pemimpin.',
   'hard',
   '[
     { "reference": "Yohanes 15:13", "principle": "Tidak ada kasih yang lebih besar daripada memberikan nyawa bagi sahabat-sahabatnya.", "context": "Yohanes menghargai pengorbanan yang nyata demi menyelamatkan pihak lain; namun teks ini juga membedakan pengorbanan yang membawa kehidupan dari dorongan untuk merasa diri sebagai penyelamat." },
     { "reference": "Filipi 2:3-4", "principle": "Mengutamakan kepentingan orang lain dengan kerendahan hati.", "context": "Paulus memandang kepentingan pihak lain lewat kacamata kerendahan hati; memilih berbagi tanggung jawab bersama seluruh pemangku kepentingan bukan tanda kelemahan." },
     { "reference": "Amsal 11:14", "principle": "Keberhasilan memerlukan nasihat yang bijaksana.", "context": "Amsal menautkan keberhasilan pada nasihat yang sungguh-sungguh; keputusan yang menyelamatkan banyak orang tidak dibangun atas pengorbanan aset semata." }
   ]'::jsonb,
   'Kepemimpinan bukan hanya tentang mempertahankan posisi, tetapi juga tentang tanggung jawab dan pengorbanan yang bijaksana.',
   'Apakah pengorbanan yang kamu lakukan benar-benar membawa kehidupan bagi orang lain, atau hanya membuatmu merasa harus menjadi penyelamat?')
on conflict (id) do update set
  category = excluded.category, title = excluded.title, scenario = excluded.scenario,
  difficulty = excluded.difficulty, biblical_wisdom = excluded.biblical_wisdom,
  lesson = excluded.lesson, reflection = excluded.reflection, updated_at = now();

insert into public.case_decisions (case_id, option_code, decision_text, capital_percent, trust_delta, integrity_delta, wisdom_delta, impact_delta) values
  ('WF-001','A','Mengambil penawaran tersebut untuk meningkatkan margin keuntungan.',20,-5,-8,-2,-6),
  ('WF-001','B','Menolak pemasok dan mempertahankan pemasok lama.',-8,3,6,2,4),
  ('WF-001','C','Menegosiasikan harga dan meminta bukti praktik ketenagakerjaan yang layak.',5,2,3,5,3),
  ('WF-001','D','Membentuk kerja sama jangka panjang dengan pemasok lokal yang lebih kecil.',-12,6,7,3,9),
  ('WF-002','A','Mengurangi pemeriksaan kualitas untuk meningkatkan efisiensi.',15,-6,-7,-3,-5),
  ('WF-002','B','Mempertahankan seluruh pemeriksaan seperti biasa.',-8,4,5,2,3),
  ('WF-002','C','Menggunakan sistem pemeriksaan berbasis risiko.',5,2,2,6,2),
  ('WF-002','D','Menginvestasikan dana untuk meningkatkan sistem kualitas secara menyeluruh.',-15,6,6,5,7),
  ('WF-003','A','Menerima seluruh persyaratan investor demi pertumbuhan cepat.',30,-6,-8,-4,-10),
  ('WF-003','B','Menolak investasi dan mempertahankan kendali penuh.',-10,4,5,1,4),
  ('WF-003','C','Menegosiasikan ulang persyaratan agar visi bisnis tetap terjaga.',10,3,5,7,5),
  ('WF-003','D','Mengundang investor lain dengan pertumbuhan yang lebih lambat.',-5,5,7,4,7),
  ('WF-004','A','Menurunkan harga secara agresif untuk mengalahkan kompetitor.',-15,2,1,-3,-2),
  ('WF-004','B','Mempertahankan harga dan kualitas produk.',-8,4,4,3,3),
  ('WF-004','C','Mengembangkan nilai tambah tanpa mengikuti perang harga.',-5,5,3,6,5),
  ('WF-004','D','Mengurangi beberapa spesifikasi produk agar harga lebih kompetitif, dengan informasi transparan.',8,-2,1,3,-1),
  ('WF-005','A','Membiarkannya karena hasil kerjanya sangat dibutuhkan.',10,-8,-9,-4,-6),
  ('WF-005','B','Memberikan teguran resmi dan menetapkan batas perilaku.',-5,4,6,4,3),
  ('WF-005','C','Melakukan pembinaan personal dan mediasi dengan tim.',-8,6,5,7,5),
  ('WF-005','D','Memindahkannya ke posisi individual yang minim interaksi tim.',3,1,2,3,1),
  ('WF-006','A','Memberikan bantuan penuh tanpa mempertimbangkan kemampuan keuangan perusahaan.',-18,7,5,-2,7),
  ('WF-006','B','Menolak karena perusahaan harus memprioritaskan kestabilan finansial.',3,-7,-3,1,-6),
  ('WF-006','C','Memberikan bantuan sebagian dengan kesepakatan pengembalian yang manusiawi.',-8,5,5,6,5),
  ('WF-006','D','Menghubungkan karyawan dengan bantuan eksternal dan memberikan fleksibilitas kerja.',-3,3,3,5,6),
  ('WF-007','A','Memihak kepala divisi yang memiliki kontribusi terbesar bagi perusahaan.',5,-6,-5,-3,-4),
  ('WF-007','B','Menghukum keduanya agar konflik segera berhenti.',-5,-3,2,-3,-2),
  ('WF-007','C','Mengadakan mediasi dan mengevaluasi tanggung jawab berdasarkan fakta.',-5,5,5,7,4),
  ('WF-007','D','Memisahkan kedua divisi dan mengubah struktur pelaporan.',-10,2,3,5,2),
  ('WF-008','A','Memilih kandidat pertama berdasarkan pencapaian bisnis.',12,-3,1,-2,-2),
  ('WF-008','B','Memilih kandidat kedua karena kemampuan membangun manusia.',-8,5,4,3,6),
  ('WF-008','C','Memilih kandidat pertama dengan program pengembangan kepemimpinan yang ketat.',5,1,2,5,2),
  ('WF-008','D','Menunda promosi dan memberikan proyek kepemimpinan kepada keduanya.',-5,3,3,7,3),
  ('WF-009','A','Menggunakan klaim promosi tersebut untuk memaksimalkan penjualan.',25,-7,-8,-3,-5),
  ('WF-009','B','Menolak promosi dan hanya menggunakan informasi produk yang dapat dibuktikan.',3,5,6,3,4),
  ('WF-009','C','Mengubah materi promosi agar tetap menarik tetapi tidak menyesatkan.',12,3,4,6,3),
  ('WF-009','D','Mengalihkan anggaran promosi untuk membangun komunitas pelanggan jangka panjang.',-5,7,5,5,8),
  ('WF-010','A','Membalas secara terbuka dengan bukti untuk membela reputasi perusahaan.',3,-4,1,-3,-2),
  ('WF-010','B','Meminta maaf dan memberikan kompensasi penuh tanpa pemeriksaan.',-12,6,2,-2,3),
  ('WF-010','C','Menghubungi pelanggan, memeriksa fakta, dan memberikan solusi proporsional.',-5,5,5,6,3),
  ('WF-010','D','Tidak merespons di media sosial dan menunggu isu mereda.',2,-6,-2,-3,-4),
  ('WF-011','A','Menarik seluruh produk dari pasar untuk mencegah risiko lebih lanjut.',-20,7,8,5,8),
  ('WF-011','B','Menunggu laporan pelanggan sebelum mengambil tindakan.',10,-7,-8,-5,-7),
  ('WF-011','C','Menghentikan pengiriman sementara dan melakukan pemeriksaan menyeluruh.',-10,4,6,7,5),
  ('WF-011','D','Mengumumkan potensi masalah dan menawarkan penggantian kepada pelanggan terdampak.',-12,6,5,6,6),
  ('WF-012','A','Menjual data karena peluang pendapatannya sangat besar.',25,-10,-10,-5,-8),
  ('WF-012','B','Menolak penawaran dan tidak membagikan data pelanggan.',-3,5,7,3,5),
  ('WF-012','C','Menawarkan kerja sama hanya dengan data anonim yang aman dan sesuai persetujuan.',8,3,5,7,4),
  ('WF-012','D','Meminta persetujuan pelanggan terlebih dahulu sebelum menjalankan kerja sama.',-5,7,6,6,5),
  ('WF-013','A','Menerima kontrak dan meminta tim bekerja lembur untuk memenuhi target.',25,-5,-5,-3,-4),
  ('WF-013','B','Menolak kontrak karena kapasitas perusahaan belum memadai.',-5,2,4,2,2),
  ('WF-013','C','Menerima kontrak dengan jadwal bertahap dan tambahan tenaga kerja.',10,4,5,6,5),
  ('WF-013','D','Membagi sebagian pekerjaan kepada mitra bisnis yang memenuhi standar perusahaan.',15,2,2,5,3),
  ('WF-014','A','Menunda sebagian pembayaran gaji sampai pelanggan melunasi tagihan.',5,-10,-8,-3,-7),
  ('WF-014','B','Menggunakan tabungan pribadi untuk mempertahankan pembayaran seluruh kewajiban.',-20,5,6,2,5),
  ('WF-014','C','Bernegosiasi dengan pemasok dan pelanggan untuk mengatur ulang jadwal pembayaran.',2,2,4,7,3),
  ('WF-014','D','Mengambil pinjaman jangka pendek dengan bunga tinggi untuk menjaga operasional.',15,1,-1,-4,-2),
  ('WF-015','A','Memperbaiki mesin utama meskipun membutuhkan biaya besar.',-18,4,5,4,3),
  ('WF-015','B','Menggunakan mesin alternatif untuk menjaga produksi tetap berjalan.',8,-3,-4,-2,-3),
  ('WF-015','C','Mengurangi produksi sementara sambil mencari solusi teknis yang lebih efisien.',-10,2,4,7,2),
  ('WF-015','D','Menyewa mesin pengganti dari perusahaan lain.',-8,3,3,5,2),
  ('WF-016','A','Menerima tawaran karena keuntungan finansial sangat besar.',35,-8,-7,-3,-8),
  ('WF-016','B','Menolak tawaran demi mempertahankan perusahaan dan karyawan.',-5,5,6,2,7),
  ('WF-016','C','Menegosiasikan perlindungan karyawan sebagai bagian dari kesepakatan.',20,3,5,7,6),
  ('WF-016','D','Menawarkan skema akuisisi bertahap dengan masa transisi dan perlindungan pekerjaan.',12,5,4,8,7),
  ('WF-017','A','Mengalokasikan sebagian besar keuntungan untuk program sosial.',-20,8,6,1,12),
  ('WF-017','B','Memprioritaskan ekspansi bisnis dan menunda program sosial.',15,1,1,2,-3),
  ('WF-017','C','Menetapkan anggaran bantuan yang terukur dan berkelanjutan.',-8,5,5,6,7),
  ('WF-017','D','Mengembangkan program kolaborasi dengan komunitas dan mitra eksternal.',-5,6,4,7,10),
  ('WF-018','A','Menerima kerja sama karena kebutuhan finansial perusahaan.',25,-8,-10,-4,-9),
  ('WF-018','B','Menolak kerja sama meskipun perusahaan sedang membutuhkan dana.',-12,4,8,3,7),
  ('WF-018','C','Menerima kerja sama dengan syarat perubahan praktik bisnis yang merugikan.',8,2,5,7,5),
  ('WF-018','D','Mengajak perusahaan membangun program perbaikan bersama sebelum kontrak jangka panjang.',-5,5,7,8,9),
  ('WF-019','A','Terus bekerja untuk memanfaatkan momentum pertumbuhan.',20,-6,-3,-5,-4),
  ('WF-019','B','Mengurangi aktivitas bisnis untuk mengembalikan keseimbangan hidup.',-12,4,4,6,3),
  ('WF-019','C','Membangun sistem delegasi dan memperkuat kepemimpinan tim.',-8,3,4,8,5),
  ('WF-019','D','Mempertahankan pertumbuhan dengan menetapkan batas waktu dan prioritas yang jelas.',8,2,3,7,4),
  ('WF-020','A','Mengambil seluruh risiko pribadi dan mengorbankan sebagian besar aset pribadi demi menyelamatkan perusahaan.',-25,8,7,4,8),
  ('WF-020','B','Mengurangi skala perusahaan agar dapat bertahan tanpa mengorbankan terlalu banyak pihak.',-12,4,6,7,5),
  ('WF-020','C','Mengajak seluruh pemangku kepentingan berbagi tanggung jawab dan risiko secara transparan.',-8,6,5,9,7),
  ('WF-020','D','Menjual sebagian aset perusahaan untuk menyelamatkan unit bisnis yang paling berdampak.',5,2,3,6,6)
on conflict (case_id, option_code) do update set
  decision_text = excluded.decision_text, capital_percent = excluded.capital_percent,
  trust_delta = excluded.trust_delta, integrity_delta = excluded.integrity_delta,
  wisdom_delta = excluded.wisdom_delta, impact_delta = excluded.impact_delta;

-- ============================================================================
-- Verifikasi setelah dijalankan di SQL Editor:
--   select count(*) from public.cases;           -- harapkan 20
--   select count(*) from public.case_decisions;  -- harapkan 80
--   select category, count(*) from public.cases group by category order by category;
-- ============================================================================
